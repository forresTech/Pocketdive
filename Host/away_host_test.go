// SPDX-License-Identifier: GPL-3.0-only
package main

import (
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/gorilla/websocket"
)

func TestAwaySession(t *testing.T) {
	// The panel event pipe must hide the code before the first frame.
	panel = true
	defer func() { panel = false }()
	host := &Host{demo: true, token: strings.Repeat("a", 43), visible: make(chan struct{}, 1), updates: make(chan string, 8)}
	host.relayed.Store(true)
	s := httptest.NewServer(host)
	defer s.Close()
	c, _, err := websocket.DefaultDialer.Dial("ws"+s.URL[4:]+"/session", http.Header{"Authorization": {"Bearer " + host.token}})
	if err != nil {
		t.Fatal(err)
	}
	defer c.Close()
	c.SetReadDeadline(time.Now().Add(5 * time.Second))
	if err := c.WriteJSON(Event{Op: "frame"}); err != nil {
		t.Fatal(err)
	}
	msg := make(chan string, 8)
	go func() {
		defer close(msg)
		for {
			kind, b, e := c.ReadMessage()
			if e != nil {
				return
			}
			if kind == websocket.BinaryMessage {
				msg <- "image"
			} else {
				msg <- string(b)
			}
		}
	}()
	select {
	case <-msg:
		t.Fatal("captured before menu closed")
	case <-time.After(75 * time.Millisecond):
	}
	host.visible <- struct{}{}
	expect := func(want string) {
		t.Helper()
		if got := <-msg; got != want {
			t.Fatalf("want %q got %q", want, got)
		}
	}
	expect("relay")
	expect("image")
	c.WriteJSON(Event{Op: "frame"})
	expect("same")
	c.WriteJSON(Event{Op: "mic"})
	host.updates <- "listening"
	expect("listening")
	c.WriteJSON(Event{Op: "mute"})
	host.updates <- "muted"
	expect("muted")
	c.Close()
	for range msg {
	}
	for i := 0; i < 100 && host.busy.Load(); i++ {
		time.Sleep(time.Millisecond)
	}
	if host.busy.Load() {
		t.Fatal("session not released")
	}
}
