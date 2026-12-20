// SPDX-License-Identifier: GPL-3.0-only
package away

import (
	"bytes"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"os"
	"pocketdive.local/host/relay"
	"strconv"
	"strings"
	"testing"
	"time"
)

func TestBridge(t *testing.T) {
	for _, mode := range []string{"direct", "relay"} {
		t.Run(mode, func(t *testing.T) {
			key := strings.Repeat("K", 43)
			hash := sha256.Sum256([]byte(key))
			server := httptest.NewServer(&relay.Server{HostHash: hex.EncodeToString(hash[:])})
			defer server.Close()
			origin := "ws" + server.URL[4:]
			if file := os.Getenv("POCKETDIVE_TEST_CONFIG"); file != "" {
				data, e := os.ReadFile(file)
				var cfg struct{ Domain, Key string }
				if e != nil || json.Unmarshal(data, &cfg) != nil {
					t.Fatal("test configuration unavailable")
				}
				origin, key = "wss://"+cfg.Domain, cfg.Key
			}
			secret := base64.RawURLEncoding.EncodeToString(randBytes(32))
			if c, e := dial(origin, "host", secret, strings.Repeat("X", 43)); e == nil {
				c.Close()
				t.Fatal("bad registration accepted")
			}
			c, err := dial(origin, "host", secret, key)
			if err != nil {
				t.Fatal(err)
			}
			defer c.Close()
			if _, b, e := c.ReadMessage(); e != nil || string(b) != "ready" {
				t.Fatal("registration failed")
			}
			status := func(ticket string, want int) {
				req, _ := http.NewRequest("GET", "http"+origin[2:]+"/status", nil)
				req.Header.Set("Authorization", ticket)
				res, e := http.DefaultClient.Do(req)
				if e != nil {
					t.Fatal(e)
				}
				res.Body.Close()
				if res.StatusCode != want {
					t.Fatal(res.StatusCode, want)
				}
			}
			status(Ticket("no"), 404)
			status(Ticket(secret), 204)
			ln, err := net.Listen("tcp4", "127.0.0.1:0")
			if err != nil {
				t.Fatal(err)
			}
			defer ln.Close()
			route := make(chan string, 1)
			go func() { defer c.Close(); hostSession(c, secret, ln.Addr().String(), func(s string) { route <- s }) }()
			port, err := Phone(origin, secret, mode == "relay")
			if err != nil {
				t.Fatal(err)
			}
			phone, e := net.Dial("tcp4", "127.0.0.1:"+strconv.Itoa(port))
			if e != nil {
				t.Fatal(e)
			}
			defer phone.Close()
			deadline := time.Now().Add(18 * time.Second)
			ln.(*net.TCPListener).SetDeadline(deadline)
			host, e := ln.Accept()
			if e != nil {
				t.Fatal(e)
			}
			defer host.Close()
			phone.SetDeadline(deadline)
			host.SetDeadline(deadline)
			if got := <-route; got != mode {
				t.Fatalf("expected %s, got %s", mode, got)
			}
			status(Ticket(secret), 409)
			if c, e := dial(origin, "phone", secret, ""); e == nil {
				c.Close()
				t.Fatal("second phone admitted")
			}
			for _, stream := range [][2]net.Conn{{phone, host}, {host, phone}} {
				payload := randBytes(211123)
				go stream[0].Write(payload)
				dst := make([]byte, len(payload))
				if _, err := io.ReadFull(stream[1], dst); err != nil || !bytes.Equal(payload, dst) {
					t.Fatalf("transfer failed: %v", err)
				}
			}
			phone.Close()
			if _, e := host.Read(make([]byte, 1)); e != io.EOF {
				t.Fatalf("disconnect: %v", e)
			}
			time.Sleep(150 * time.Millisecond)
		})
	}
}
func randBytes(n int) []byte { b := make([]byte, n); rand.Read(b); return b }
