// SPDX-License-Identifier: GPL-3.0-only
package main

import (
	"encoding/base64"
	"encoding/json"
	"io"
	"net/http"
	"regexp"
	"strings"
	"time"
	"unicode/utf8"
)

// A one-shot request travels inside the same authenticated, pinned TLS tunnel.
// Never feed transcripts into the viewer event parser or a command line.
type quickRequest struct {
	ID      string `json:"id"`
	Text    string `json:"text"`
	Expires int64  `json:"expires"`
}
type quickGate struct {
	issue   func(string)
	replies chan string
	seen    map[string]int64 // guarded by the host's one-session reservation
}

var quickID = regexp.MustCompile(`(?i)^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$`)

func (h *Host) quickTask(w http.ResponseWriter, r *http.Request) {
	q := h.quick
	if q == nil || r.Method != "POST" || r.Header.Get("Content-Type") != "application/json" {
		w.WriteHeader(404)
		return
	}
	if !h.busy.CompareAndSwap(false, true) {
		w.WriteHeader(409)
		return
	}
	// The phone disconnects once the Mac accepts the task. Hold the microphone
	// reservation locally until the menu process finishes its handoff.
	defer func() {
		if q != nil {
			h.busy.Store(false)
		}
	}()
	_ = http.NewResponseController(w).SetReadDeadline(time.Now().Add(5 * time.Second))
	data, err := io.ReadAll(http.MaxBytesReader(w, r.Body, 4096))
	var req quickRequest
	now := time.Now().Unix()
	if err != nil || !utf8.Valid(data) || json.Unmarshal(data, &req) != nil || !quickID.MatchString(req.ID) ||
		strings.TrimSpace(req.Text) == "" || len(req.Text) > 1024 || strings.ContainsRune(req.Text, 0) ||
		req.Expires <= now || req.Expires > now+60 {
		w.WriteHeader(400)
		return
	}
	for id, until := range q.seen {
		if until <= now {
			delete(q.seen, id)
		}
	}
	if _, exists := q.seen[req.ID]; exists {
		w.WriteHeader(409)
		return
	}
	q.seen[req.ID] = now + 90
	q.issue(base64.StdEncoding.EncodeToString(data))
	accepted := q.wait(req.ID, 5*time.Second)
	if accepted == "declined" {
		w.WriteHeader(503)
		return
	}
	// An ambiguous handoff must not be replayed or collide with a new session.
	go func(g *quickGate) {
		g.wait(req.ID, 105*time.Second)
		h.busy.Store(false)
	}(q)
	q = nil
	if accepted != "accepted" {
		w.WriteHeader(504)
		return
	}
	w.WriteHeader(202)
}

func (q *quickGate) wait(id string, limit time.Duration) string {
	deadline := time.NewTimer(limit)
	defer deadline.Stop()
	for {
		select {
		case line := <-q.replies:
			if result, ok := strings.CutPrefix(line, "quick "+id+" "); ok {
				return result
			}
		case <-deadline.C:
			return ""
		}
	}
}
