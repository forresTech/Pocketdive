// SPDX-License-Identifier: GPL-3.0-only
package main

import (
	"log"
	"net/http"
	"os"
	"pocketdive.local/host/relay"
	"time"
)

func main() {
	hash := os.Getenv("HOST_SHA256")
	if len(hash) != 64 {
		log.Fatal("Missing host registration")
	}
	s := http.Server{Addr: ":" + os.Getenv("PORT"), Handler: &relay.Server{HostHash: hash}, ReadHeaderTimeout: 5 * time.Second, WriteTimeout: 8 * time.Second, IdleTimeout: 30 * time.Second, MaxHeaderBytes: 8192}
	log.Fatal(s.ListenAndServe())
}
