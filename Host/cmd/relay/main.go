// SPDX-License-Identifier: GPL-3.0-only
package main

import (
	"encoding/hex"
	"log"
	"net/http"
	"os"
	"pocketdive.local/host/relay"
	"time"
)

func main() {
	hashes := []string{os.Getenv("HOST_SHA256")}
	if second := os.Getenv("SECOND_HOST_SHA256"); second != "" {
		hashes = append(hashes, second)
	}
	for i, hash := range hashes {
		b, err := hex.DecodeString(hash)
		if err != nil || len(b) != 32 || hex.EncodeToString(b) != hash || (i > 0 && hashes[0] == hash) {
			log.Fatal("Missing, invalid or duplicate host registration")
		}
	}
	s := http.Server{Addr: ":" + os.Getenv("PORT"), Handler: relay.New(hashes...), ReadHeaderTimeout: 5 * time.Second, WriteTimeout: 8 * time.Second, IdleTimeout: 30 * time.Second, MaxHeaderBytes: 8192}
	log.Fatal(s.ListenAndServe())
}
