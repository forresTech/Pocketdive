// SPDX-License-Identifier: GPL-3.0-only
package main

import (
	"bytes"
	"encoding/base64"
	"encoding/json"
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

func TestQuickTask(t *testing.T) {
	h := &Host{token: strings.Repeat("K", 43)}
	req := quickRequest{ID: "12345678-0000-4000-8000-000000000001", Text: "Synthetic test", Expires: time.Now().Unix() + 30}
	send := func(key string, v quickRequest, want int) {
		t.Helper()
		data, _ := json.Marshal(v)
		r := httptest.NewRequest("POST", "https://localhost/quick", bytes.NewReader(data))
		r.Header.Set("Content-Type", "application/json")
		r.Header.Set("Authorization", "Bearer "+key)
		w := httptest.NewRecorder()
		h.ServeHTTP(w, r)
		if w.Code != want {
			t.Fatalf("got %d, want %d", w.Code, want)
		}
	}
	send(h.token, req, 404)
	count := 0
	q := &quickGate{seen: make(map[string]int64), replies: make(chan string, 4)}
	h.quick = q
	q.issue = func(data string) {
		count++
		raw, e := base64.StdEncoding.DecodeString(data)
		var got quickRequest
		if e != nil || json.Unmarshal(raw, &got) != nil || got.Text != req.Text {
			t.Fatal("corrupt handoff")
		}
		q.replies <- "quick invalid accepted"
		q.replies <- "quick " + got.ID + " accepted"
	}
	send("bad", req, 401)
	invalid := req
	invalid.Expires -= 60
	send(h.token, invalid, 400)
	invalid = req
	invalid.Text = strings.Repeat("x", 1025)
	send(h.token, invalid, 400)
	invalid = req
	invalid.ID = "not an id"
	send(h.token, invalid, 400)
	send(h.token, req, 202)
	other := req
	other.ID = "22345678-0000-4000-8000-000000000002"
	send(h.token, other, 409)
	q.replies <- "quick " + req.ID + " done"
	for range 100 {
		if !h.busy.Load() {
			break
		}
		time.Sleep(time.Millisecond)
	}
	if h.busy.Load() {
		t.Fatal("still busy after speech")
	}
	send(h.token, req, 409)
	if count != 1 {
		t.Fatal("unexpected execution")
	}
	q.issue = func(string) { q.replies <- "quick " + other.ID + " declined" }
	send(h.token, other, 503)
	if h.busy.Load() {
		t.Fatal("still busy after decline")
	}
}
