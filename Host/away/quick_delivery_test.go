// SPDX-License-Identifier: GPL-3.0-only
package away

import (
	"crypto/sha256"
	"encoding/hex"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"pocketdive.local/host/relay"
)

// A one-shot HTTPS response must reach the phone before the transport shuts down.
func TestQuickDelivery(t *testing.T) {
	for _, mode := range []string{"direct", "relay"} {
		t.Run(mode, func(t *testing.T) {
			key := strings.Repeat("K", 43)
			hash := sha256.Sum256([]byte(key))
			srv := httptest.NewServer(relay.New(hex.EncodeToString(hash[:])))
			defer srv.Close()
			origin := "ws" + srv.URL[4:]
			secret := "synthetic"
			c, e := dial(origin, "host", secret, key)
			if e != nil {
				t.Fatal(e)
			}
			defer c.Close()
			if _, b, e := c.ReadMessage(); e != nil || string(b) != "ready" {
				t.Fatal("registration failed")
			}
			got := make(chan bool, 1)
			endpoint := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
				_, _ = io.ReadAll(r.Body)
				got <- true
				w.WriteHeader(202)
			}))
			defer endpoint.Close()
			route := make(chan string, 1)
			go hostSession(c, secret, endpoint.Listener.Addr().String(), func(s string) { route <- s })
			port, e := Phone(origin, secret, mode == "relay")
			if e != nil {
				t.Fatal(e)
			}
			client := endpoint.Client()
			defer client.CloseIdleConnections()
			client.Timeout = 10 * time.Second
			res, e := client.Post(fmt.Sprintf("https://127.0.0.1:%d/quick", port), "application/json", strings.NewReader("{}"))
			select {
			case <-got:
			default:
				t.Fatal("not received")
			}
			if e != nil {
				t.Fatalf("accepted but no receipt: %v", e)
			}
			defer res.Body.Close()
			if actual := <-route; actual != mode {
				t.Fatalf("expected %s, got %s", mode, actual)
			}
			if res.StatusCode != 202 {
				t.Fatal(res.StatusCode)
			}
		})
	}
}
