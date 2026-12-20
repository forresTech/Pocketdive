// SPDX-License-Identifier: GPL-3.0-only
// Package away carries Pocketdive's existing pinned TLS connection unchanged.
// Only the two local loopback sockets ever see the inner TLS stream endpoints.
package away

import (
	"context"
	"crypto/aes"
	"crypto/cipher"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"io"
	"net"
	"net/http"
	"time"

	"github.com/gorilla/websocket"
	"github.com/pion/webrtc/v4"
)

func Ticket(secret string) string {
	sum := sha256.Sum256([]byte("pocketdive/status/" + secret))
	return hex.EncodeToString(sum[:])
}

func dial(origin, role, secret, key string) (*websocket.Conn, error) {
	ticket := Ticket(secret)
	h := http.Header{"Authorization": {ticket}}
	if role == "host" {
		h.Set("Authorization", key)
		h.Set("X-Phone", ticket)
	}
	d := websocket.Dialer{HandshakeTimeout: 8 * time.Second}
	c, _, err := d.Dial(origin+"/"+role, h)
	if err != nil {
		return nil, err
	}
	c.SetReadLimit(64 << 10)
	c.SetPingHandler(func(s string) error {
		c.SetReadDeadline(time.Now().Add(55 * time.Second))
		return c.WriteControl(websocket.PongMessage, []byte(s), time.Now().Add(3*time.Second))
	})
	c.SetReadDeadline(time.Now().Add(55 * time.Second))
	return c, nil
}

// Serve registers a single Mac until the menu closes or sharing is stopped.
// Re-register after each session or an interrupted network connection.
func Serve(origin, key, secret, addr string, status func(string)) {
	delay := time.Second
	for {
		c, err := dial(origin, "host", secret, key)
		if err == nil {
			_, msg, err := c.ReadMessage()
			if err == nil && string(msg) == "ready" {
				delay = time.Second
				status("online")
				hostSession(c, secret, addr, status)
			}
			c.Close()
		}
		status("offline")
		time.Sleep(delay)
		delay = min(30*time.Second, delay*2)
	}
}

func hostSession(c *websocket.Conn, secret, addr string, status func(string)) {
	offer, err := receive(c, secret, "offer")
	if err != nil {
		return
	}
	c.SetReadDeadline(time.Now().Add(12 * time.Second))
	pc, opened, err := negotiate(c, secret, &offer)
	if err != nil {
		return
	}
	defer pc.Close()
	_, mode, err := c.ReadMessage()
	if err != nil {
		return
	}
	var direct io.ReadWriteCloser
	switch string(mode) {
	case "direct":
		select {
		case direct = <-opened:
		case <-time.After(3 * time.Second):
			return
		}
	case "relay":
		pc.Close()
	default:
		return
	}
	local, err := net.DialTimeout("tcp4", addr, time.Second)
	if err != nil {
		return
	}
	defer local.Close()
	status(string(mode))
	bridge(local, c, direct)
}

// Phone accepts exactly one loopback connection from the native pinned client.
func Phone(origin, secret string, forceRelay bool) (int, error) {
	ln, err := net.ListenTCP("tcp4", &net.TCPAddr{IP: net.IPv4(127, 0, 0, 1)})
	if err != nil {
		return 0, err
	}
	port := ln.Addr().(*net.TCPAddr).Port
	go func() {
		ln.SetDeadline(time.Now().Add(5 * time.Second))
		local, err := ln.AcceptTCP()
		ln.Close()
		if err != nil {
			return
		}
		defer local.Close()
		c, err := dial(origin, "phone", secret, "")
		if err != nil {
			return
		}
		defer c.Close()
		c.SetReadDeadline(time.Now().Add(12 * time.Second))
		pc, opened, err := negotiate(c, secret, nil)
		if err != nil {
			return
		}
		defer pc.Close()
		var direct io.ReadWriteCloser
		if !forceRelay {
			select {
			case direct = <-opened:
			case <-time.After(3 * time.Second):
			}
		}
		mode := "direct"
		if direct == nil {
			mode = "relay"
			pc.Close()
		}
		if c.WriteMessage(websocket.TextMessage, []byte(mode)) != nil {
			return
		}
		bridge(local, c, direct)
	}()
	return port, nil
}

func signalBox(secret string) cipher.AEAD {
	key := sha256.Sum256([]byte("pocketdive/signal/" + secret))
	block, _ := aes.NewCipher(key[:])
	box, _ := cipher.NewGCMWithRandomNonce(block)
	return box
}

func receive(c *websocket.Conn, secret, role string) (desc webrtc.SessionDescription, err error) {
	_, msg, err := c.ReadMessage()
	if err != nil {
		return desc, err
	}
	plain, err := signalBox(secret).Open(nil, nil, msg, []byte(role))
	if err != nil {
		return desc, err
	}
	err = json.Unmarshal(plain, &desc)
	if desc.Type.String() != role {
		return desc, errors.New("unexpected description")
	}
	return desc, err
}

func negotiate(c *websocket.Conn, secret string, offer *webrtc.SessionDescription) (*webrtc.PeerConnection, <-chan io.ReadWriteCloser, error) {
	var settings webrtc.SettingEngine
	settings.DetachDataChannels()
	settings.SetSTUNGatherTimeout(1200 * time.Millisecond)
	settings.SetICETimeouts(4*time.Second, 6*time.Second, time.Second)
	api := webrtc.NewAPI(webrtc.WithSettingEngine(settings))
	pc, err := api.NewPeerConnection(webrtc.Configuration{ICEServers: []webrtc.ICEServer{{URLs: []string{"stun:stun.cloudflare.com:3478"}}}})
	if err != nil {
		return nil, nil, err
	}
	ok := false
	defer func() {
		if !ok {
			pc.Close()
		}
	}()
	id, negotiated := uint16(0), true
	dc, err := pc.CreateDataChannel("pocketdive", &webrtc.DataChannelInit{ID: &id, Negotiated: &negotiated})
	if err != nil {
		return nil, nil, err
	}
	opened := make(chan io.ReadWriteCloser, 1)
	dc.OnOpen(func() {
		if stream, e := dc.Detach(); e == nil {
			opened <- stream
		}
	})
	var desc webrtc.SessionDescription
	if offer == nil {
		desc, err = pc.CreateOffer(nil)
	} else if err = pc.SetRemoteDescription(*offer); err == nil {
		desc, err = pc.CreateAnswer(nil)
	}
	if err != nil {
		return nil, nil, err
	}
	gathered := webrtc.GatheringCompletePromise(pc)
	if err = pc.SetLocalDescription(desc); err != nil {
		return nil, nil, err
	}
	select {
	case <-gathered:
	case <-time.After(1500 * time.Millisecond):
	}
	msg, err := json.Marshal(pc.LocalDescription())
	if err != nil {
		return nil, nil, err
	}
	c.SetWriteDeadline(time.Now().Add(4 * time.Second))
	if err = c.WriteMessage(websocket.BinaryMessage, signalBox(secret).Seal(nil, nil, msg, []byte(desc.Type.String()))); err != nil {
		return nil, nil, err
	}
	if offer == nil {
		answer, err := receive(c, secret, "answer")
		if err != nil {
			return nil, nil, err
		}
		if err = pc.SetRemoteDescription(answer); err != nil {
			return nil, nil, err
		}
	}
	ok = true
	return pc, opened, nil
}

func bridge(local net.Conn, c *websocket.Conn, direct io.ReadWriteCloser) {
	c.SetReadDeadline(time.Now().Add(55 * time.Second))
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	// Keep the signalling socket alive for busy status. No media is sent
	// through Railway on the direct path.
	go func() {
		defer cancel()
		for {
			kind, b, err := c.ReadMessage()
			if direct != nil || err != nil || kind != websocket.BinaryMessage {
				return
			}
			if _, err = local.Write(b); err != nil {
				return
			}
		}
	}()
	if direct != nil {
		go func() { defer cancel(); io.CopyBuffer(local, struct{ io.Reader }{direct}, make([]byte, 64<<10)) }()
	}
	go func() {
		defer cancel()
		buf := make([]byte, 16<<10)
		for {
			n, err := local.Read(buf)
			if n > 0 {
				if direct != nil {
					if _, e := direct.Write(buf[:n]); e != nil {
						return
					}
				} else {
					c.SetWriteDeadline(time.Now().Add(5 * time.Second))
					if c.WriteMessage(websocket.BinaryMessage, buf[:n]) != nil {
						return
					}
				}
			}
			if err != nil {
				return
			}
		}
	}()
	<-ctx.Done()
}
