// SPDX-License-Identifier: GPL-3.0-only
// Package relay pairs one outbound Mac socket with one authorised phone.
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
	HostHash    string
	mu          sync.Mutex
	host, phone *websocket.Conn
	ticket      string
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
		if !matches(hex.EncodeToString(hash[:]), s.HostHash) || len(ticket) != 64 || len(auth) != 43 {
			w.WriteHeader(403)
			return
		}
		if s.host != nil {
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
		s.host, s.ticket = c, ticket
		go s.run(c, true)
		return
	}
	if !matches(auth, s.ticket) {
		w.WriteHeader(404)
		return
	}
	if s.phone != nil {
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
		s.phone = c
		go s.run(c, false)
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
func (s *Server) run(c *websocket.Conn, host bool) {
	done := make(chan struct{})
	defer func() {
		close(done)
		s.mu.Lock()
		defer s.mu.Unlock()
		if c != s.host && c != s.phone {
			return
		}
		s.host.Close()
		if s.phone != nil {
			s.phone.Close()
		}
		s.host, s.phone, s.ticket = nil, nil, ""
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
		peer := s.host
		if host {
			peer = s.phone
		}
		active := c == s.host || c == s.phone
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
