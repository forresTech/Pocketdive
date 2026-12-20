// SPDX-License-Identifier: GPL-3.0-only
package relay

import (
	"crypto/sha256"
	"encoding/hex"
	"github.com/gorilla/websocket"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

func TestTwoMacs(t *testing.T) {
	hash := func(key string) string { h := sha256.Sum256([]byte(key)); return hex.EncodeToString(h[:]) }
	first, second := strings.Repeat("a", 43), strings.Repeat("b", 43)
	a, b := hash("phone1"), hash("phone2")
	srv := httptest.NewServer(New(hash(first), hash(second)))
	defer srv.Close()
	dial := func(key, ticket string, want int) *websocket.Conn {
		t.Helper()
		path := "/phone"
		hdr := http.Header{}
		if key != "" {
			path = "/host"
			hdr.Set("X-Phone", ticket)
			hdr.Set("Authorization", key)
		} else {
			hdr.Set("Authorization", ticket)
		}
		c, res, err := websocket.DefaultDialer.Dial("ws"+srv.URL[4:]+path, hdr)
		if res == nil || res.StatusCode != want {
			t.Fatalf("expected HTTP %d, got %v", want, err)
		}
		if c == nil {
			res.Body.Close()
			return nil
		}
		t.Cleanup(func() { c.Close() })
		c.SetReadDeadline(time.Now().Add(4 * time.Second))
		if key != "" {
			if _, data, e := c.ReadMessage(); e != nil || string(data) != "ready" {
				t.Fatal("registration")
			}
		}
		return c
	}
	status := func(ticket string) int {
		req, _ := http.NewRequest("GET", srv.URL+"/status", nil)
		req.Header.Set("Authorization", ticket)
		res, e := srv.Client().Do(req)
		if e != nil {
			t.Fatal(e)
		}
		defer res.Body.Close()
		return res.StatusCode
	}
	h1 := dial(first, a, 101)
	dial(first, b, 409)
	dial(second, a, 409)
	h2 := dial(second, b, 101)
	if status(a) != 204 || status(b) != 204 {
		t.Fatal("missing host")
	}
	p1 := dial("", a, 101)
	if status(a) != 409 || status(b) != 204 {
		t.Fatal("busy state crossed hosts")
	}
	dial("", a, 409)
	p2 := dial("", b, 101)
	dial("", b, 409)
	send := func(from, to *websocket.Conn, payload string) {
		t.Helper()
		if err := from.WriteMessage(websocket.BinaryMessage, []byte(payload)); err != nil {
			t.Fatal(err)
		}
		if _, data, e := to.ReadMessage(); e != nil || string(data) != payload {
			t.Fatalf("misrouted data: %v", e)
		}
	}
	send(p1, h1, "one")
	send(h2, p2, "two")
	p1.Close()
	for range 100 {
		if status(a) == 404 {
			break
		}
		time.Sleep(5 * time.Millisecond)
	}
	if status(a) != 404 || status(b) != 409 {
		t.Fatal("disconnect crossed hosts")
	}
	send(p2, h2, "still connected")
	dial(first, a, 101)
	if status(a) != 204 {
		t.Fatal("failed to reconnect")
	}
}
