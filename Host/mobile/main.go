// SPDX-License-Identifier: GPL-3.0-only
//go:build ios || (darwin && cgo)

package main

import "C"
import "pocketdive.local/host/away"

//export PocketConnect
func PocketConnect(domain, secret *C.char) C.int {
	port, err := away.Phone("wss://"+C.GoString(domain), C.GoString(secret), false)
	if err != nil {
		return 0
	}
	return C.int(port)
}
func main() {}
