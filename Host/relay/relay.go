// SPDX-License-Identifier: GPL-3.0-only
// Package relay pairs each registered Mac with at most one authorised phone.
// No accounts, storage, media processing or per-request logs.
package relay

import (
	"crypto/sha256"
	"crypto/subtle"
	"encoding/hex"
	"net/http"
	"sync"
	"time"

	"github.com/gorilla/websocket"
)

type Server struct {
	mu    sync.Mutex
	slots []*slot
}

type slot struct {
	hostHash    string
	host, phone *websocket.Conn
	ticket      string
}

func New(hashes ...string) *Server {
	s := &Server{}
	for _, hash := range hashes {
		s.slots = append(s.slots, &slot{hostHash: hash})
	}
	return s
}

func (s *Server) byTicket(ticket string) *slot {
	for _, m := range s.slots {
		if matches(ticket, m.ticket) {
			return m
		}
	}
	return nil
}

func matches(a, b string) bool {
	return len(a) == 64 && subtle.ConstantTimeCompare([]byte(a), []byte(b)) == 1
}
func (s *Server) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Cache-Control", "no-store")
	if r.Method != "GET" || r.Header.Get("Origin") != "" {
		w.WriteHeader(403)
		return
	}
	if r.URL.Path == "/health" {
		w.WriteHeader(204)
		return
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	auth := r.Header.Get("Authorization")
	if r.URL.Path == "/host" {
		hash := sha256.Sum256([]byte(auth))
		ticket := r.Header.Get("X-Phone")
		var m *slot
		for _, candidate := range s.slots {
			if matches(hex.EncodeToString(hash[:]), candidate.hostHash) {
				m = candidate
				break
			}
		}
		if m == nil || len(ticket) != 64 || len(auth) != 43 {
			w.WriteHeader(403)
			return
		}
		if m.host != nil || s.byTicket(ticket) != nil {
			w.WriteHeader(409)
			return
		}
		c := upgrade(w, r)
		if c == nil {
			return
		}
		c.SetWriteDeadline(time.Now().Add(3 * time.Second))
		if c.WriteMessage(websocket.TextMessage, []byte("ready")) != nil {
			c.Close()
			return
		}
		m.host, m.ticket = c, ticket
		go s.run(m, c, true)
		return
	}
	m := s.byTicket(auth)
	if m == nil {
		w.WriteHeader(404)
		return
	}
	if m.phone != nil {
		w.WriteHeader(409)
		return
	}
	switch r.URL.Path {
	case "/status":
		w.WriteHeader(204)
	case "/phone":
		c := upgrade(w, r)
		if c == nil {
			return
		}
		m.phone = c
		go s.run(m, c, false)
	default:
		w.WriteHeader(404)
	}
}
func upgrade(w http.ResponseWriter, r *http.Request) *websocket.Conn {
	up := websocket.Upgrader{HandshakeTimeout: 3 * time.Second}
	c, err := up.Upgrade(w, r, nil)
	if err != nil {
		return nil
	}
	c.SetReadLimit(64 << 10)
	return c
}
func (s *Server) run(m *slot, c *websocket.Conn, host bool) {
	done := make(chan struct{})
	defer func() {
		close(done)
		s.mu.Lock()
		defer s.mu.Unlock()
		if c != m.host && c != m.phone {
			return
		}
		m.host.Close()
		if m.phone != nil {
			m.phone.Close()
		}
		m.host, m.phone, m.ticket = nil, nil, ""
	}()
	c.SetPongHandler(func(string) error { return c.SetReadDeadline(time.Now().Add(45 * time.Second)) })
	go func() {
		ticker := time.NewTicker(20 * time.Second)
		defer ticker.Stop()
		for {
			select {
			case <-ticker.C:
				if c.WriteControl(websocket.PingMessage, nil, time.Now().Add(4*time.Second)) != nil {
					c.Close()
					return
				}
			case <-done:
				return
			}
		}
	}()

	for {
		c.SetReadDeadline(time.Now().Add(45 * time.Second))
		kind, data, err := c.ReadMessage()
		if err != nil {
			return
		}
		s.mu.Lock()
		peer := m.host
		if host {
			peer = m.phone
		}
		active := c == m.host || c == m.phone
		s.mu.Unlock()
		if peer == nil || !active {
			return
		}
		peer.SetWriteDeadline(time.Now().Add(6 * time.Second))
		if peer.WriteMessage(kind, data) != nil {
			return
		}
	}
}
