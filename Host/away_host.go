// SPDX-License-Identifier: GPL-3.0-only
package main

import (
	"bufio"
	"encoding/json"
	"errors"
	"os"
	"path/filepath"
	"pocketdive.local/host/away"
	"regexp"
	"strings"
)

type awayConfig struct{ Domain, Key string }

func loadAway(demo bool, demoConfig string) awayConfig {
	dir, err := os.UserConfigDir()
	check(err)
	path := filepath.Join(dir, "Pocketdive", "away.json")
	if demoConfig != "" {
		if !demo {
			check(errors.New("test configuration requires demo"))
		}
		path = demoConfig
	}
	b, err := os.ReadFile(path)
	check(err)
	var cfg awayConfig
	check(json.Unmarshal(b, &cfg))
	if !regexp.MustCompile(`^[a-z0-9][a-z0-9.-]{1,240}[.][a-z]{2,24}$`).MatchString(cfg.Domain) || len(cfg.Key) != 43 {
		check(errors.New("invalid host configuration"))
	}
	return cfg
}

func (h *Host) serveAway(cfg awayConfig, addr string) {
	go func() {
		scanner := bufio.NewScanner(os.Stdin)
		for scanner.Scan() {
			msg := scanner.Text()
			if h.quick != nil && strings.HasPrefix(msg, "quick ") {
				select {
				case h.quick.replies <- msg:
				default:
				}
				continue
			}
			switch msg {
			case "visible":
				select {
				case h.visible <- struct{}{}:
				default:
				}
			case "listening", "muted", "unknown", "unavailable":
				select {
				case h.updates <- msg:
				default:
				}
			}
		}
		os.Exit(0)
	}()
	away.Serve("wss://"+cfg.Domain, cfg.Key, h.token, addr, func(status string) {
		h.relayed.Store(status == "relay")
		emit("away", status)
	})
}
