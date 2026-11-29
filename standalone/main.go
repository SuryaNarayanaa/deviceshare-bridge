package main

import (
	"bytes"
	"context"
	"embed"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"io"
	"log"
	"net"
	"net/http"
	"net/netip"
	"net/url"
	"os/exec"
	"regexp"
	"runtime"
	"strings"
	"sync"
	"time"

	qrcode "github.com/skip2/go-qrcode"
)

//go:embed web/index.html web/licenses/*.txt
var assets embed.FS

const (
	wireLimit   = 12 << 20
	storeLimit  = 64 << 20
	maxMessages = 512
	relayPort   = "33457"
	uiAddress   = "127.0.0.1:33458"
)

var hexID = regexp.MustCompile(`^[a-f0-9]{32}$`)

type message struct {
	room, id string
	box      []byte
	expires  time.Time
}

type mailbox struct {
	mu       sync.Mutex
	messages []message
	size     int
	uploads  chan struct{}
}

func newMailbox() *mailbox { return &mailbox{uploads: make(chan struct{}, 4)} }

func mailboxPath(path string) (string, string, bool) {
	parts := strings.Split(strings.TrimPrefix(path, "/"), "/")
	if len(parts) < 2 || len(parts) > 3 || parts[0] != "mailbox" || !hexID.MatchString(parts[1]) {
		return "", "", false
	}
	if len(parts) == 2 {
		return parts[1], "", true
	}
	return parts[1], parts[2], hexID.MatchString(parts[2])
}

func (m *mailbox) expire(now time.Time) {
	kept := m.messages[:0]
	for _, item := range m.messages {
		if now.Before(item.expires) {
			kept = append(kept, item)
		} else {
			m.size -= len(item.box)
		}
	}
	clear(m.messages[len(kept):])
	m.messages = kept
}

func (m *mailbox) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Cache-Control", "no-store")
	room, id, ok := mailboxPath(r.URL.Path)
	if !ok || r.URL.RawQuery != "" {
		http.NotFound(w, r)
		return
	}
	switch {
	case r.Method == http.MethodPost && id != "":
		select {
		case m.uploads <- struct{}{}:
			defer func() { <-m.uploads }()
		default:
			http.Error(w, "Relay busy. Try again.", http.StatusServiceUnavailable)
			return
		}
		box, err := io.ReadAll(http.MaxBytesReader(w, r.Body, wireLimit))
		if err != nil || len(box) < 40 {
			http.Error(w, "Invalid or oversized transfer", http.StatusBadRequest)
			return
		}
		m.mu.Lock()
		defer m.mu.Unlock()
		now := time.Now()
		m.expire(now)
		for _, item := range m.messages {
			if item.room == room && item.id == id {
				http.Error(w, "Duplicate transfer", http.StatusConflict)
				return
			}
		}
		if m.size+len(box) > storeLimit || len(m.messages) >= maxMessages {
			http.Error(w, "Relay full. Try again later.", http.StatusServiceUnavailable)
			return
		}
		m.messages = append(m.messages, message{room, id, box, now.Add(10 * time.Minute)})
		m.size += len(box)
		w.WriteHeader(http.StatusCreated)
	case r.Method == http.MethodGet:
		m.read(w, r, room, id)
	default:
		http.Error(w, "Method not allowed", http.StatusMethodNotAllowed)
	}
}

func (m *mailbox) read(w http.ResponseWriter, r *http.Request, room, id string) {
	m.mu.Lock()
	m.expire(time.Now())
	if id == "" {
		list := []string{}
		for _, item := range m.messages {
			if item.room == room {
				list = append(list, item.id)
			}
		}
		m.mu.Unlock()
		w.Header().Set("Content-Type", "application/json")
		json.NewEncoder(w).Encode(list)
		return
	}
	for _, item := range m.messages {
		if item.room == room && item.id == id {
			m.mu.Unlock()
			w.Header().Set("Content-Type", "application/octet-stream")
			w.Write(item.box)
			return
		}
	}
	m.mu.Unlock()
	http.NotFound(w, r)
}

var transport = &http.Client{
	Timeout:       25 * time.Second,
	CheckRedirect: func(_ *http.Request, _ []*http.Request) error { return http.ErrUseLastResponse },
}

func endpoint(raw string) (*url.URL, error) {
	target, err := url.Parse(raw)
	if err != nil || target.User != nil || target.Hostname() == "" ||
		(target.Path != "" && target.Path != "/") || target.RawQuery != "" || target.Fragment != "" {
		return nil, errors.New("Enter a relay origin")
	}
	if target.Scheme == "https" {
		return target, nil
	}
	address, err := netip.ParseAddr(target.Hostname())
	if target.Scheme == "http" && err == nil && address.IsPrivate() {
		return target, nil
	}
	return nil, errors.New("Use HTTPS or a private LAN address")
}

func localIP() string {
	if conn, err := net.Dial("udp4", "192.0.2.1:80"); err == nil {
		address := conn.LocalAddr().(*net.UDPAddr).AddrPort().Addr()
		conn.Close()
		if address.IsPrivate() {
			return address.String()
		}
	}
	ifaces, _ := net.Interfaces()
	for _, nic := range ifaces {
		if nic.Flags&net.FlagUp == 0 || nic.Flags&net.FlagLoopback != 0 {
			continue
		}
		addrs, _ := nic.Addrs()
		for _, raw := range addrs {
			prefix, err := netip.ParsePrefix(raw.String())
			if err == nil && prefix.Addr().Is4() && prefix.Addr().IsPrivate() {
				return prefix.Addr().String()
			}
		}
	}
	return ""
}

func ui(defaultRelay string, stop chan struct{}) http.Handler {
	page, _ := assets.ReadFile("web/index.html")
	mux := http.NewServeMux()
	mux.HandleFunc("GET /{$}", func(w http.ResponseWriter, _ *http.Request) {
		w.Header().Set("Content-Type", "text/html; charset=utf-8")
		w.Write(page)
	})
	mux.HandleFunc("GET /api/default", func(w http.ResponseWriter, _ *http.Request) {
		json.NewEncoder(w).Encode(defaultRelay)
	})
	mux.HandleFunc("GET /licenses/{name}", func(w http.ResponseWriter, r *http.Request) {
		body, err := assets.ReadFile("web/licenses/" + r.PathValue("name"))
		if err != nil {
			http.NotFound(w, r)
			return
		}
		w.Header().Set("Content-Type", "text/plain; charset=utf-8")
		w.Write(body)
	})
	mux.HandleFunc("POST /api/quit", func(w http.ResponseWriter, _ *http.Request) {
		w.WriteHeader(http.StatusNoContent)
		select {
		case stop <- struct{}{}:
		default:
		}
	})
	mux.HandleFunc("POST /api/transport", proxy)
	mux.HandleFunc("POST /api/invite-qr", func(w http.ResponseWriter, r *http.Request) {
		invite, err := io.ReadAll(http.MaxBytesReader(w, r.Body, 1024))
		if err != nil || !bytes.HasPrefix(invite, []byte("DS1.")) {
			http.Error(w, "Invalid invite", http.StatusBadRequest)
			return
		}
		png, err := qrcode.Encode(string(invite), qrcode.Medium, 300)
		if err != nil {
			http.Error(w, "Unable to create QR code", http.StatusBadRequest)
			return
		}
		w.Header().Set("Content-Type", "image/png")
		w.Write(png)
	})
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Host != uiAddress || (r.Method == http.MethodPost && r.Header.Get("Origin") != "http://"+uiAddress) {
			http.Error(w, "Open DeviceShare locally", http.StatusForbidden)
			return
		}
		w.Header().Set("Cache-Control", "no-store")
		w.Header().Set("X-Content-Type-Options", "nosniff")
		w.Header().Set("X-Frame-Options", "DENY")
		w.Header().Set("X-DeviceShare-UI", "1")
		mux.ServeHTTP(w, r)
	})
}

func proxy(w http.ResponseWriter, r *http.Request) {
	var input struct{ Relay, Path, Method, Body string }
	decoder := json.NewDecoder(http.MaxBytesReader(w, r.Body, wireLimit+4096))
	if decoder.Decode(&input) != nil {
		http.Error(w, "Invalid request", http.StatusBadRequest)
		return
	}
	target, err := endpoint(input.Relay)
	_, id, ok := mailboxPath(input.Path)
	if err != nil || !ok || (input.Method != "GET" && (input.Method != "POST" || id == "")) {
		http.Error(w, "Invalid relay or transfer", http.StatusBadRequest)
		return
	}
	target.Path = input.Path
	request, err := http.NewRequestWithContext(r.Context(), input.Method, target.String(), bytes.NewBufferString(input.Body))
	if err != nil {
		http.Error(w, "Invalid relay request", http.StatusBadRequest)
		return
	}
	response, err := transport.Do(request)
	if err != nil {
		http.Error(w, "Could not reach the relay", http.StatusBadGateway)
		return
	}
	defer response.Body.Close()
	body, err := io.ReadAll(io.LimitReader(response.Body, wireLimit+1))
	if err != nil || len(body) > wireLimit {
		http.Error(w, "Invalid relay response", http.StatusBadGateway)
		return
	}
	w.WriteHeader(response.StatusCode)
	w.Write(body)
}

func server(address string, handler http.Handler) *http.Server {
	return &http.Server{Addr: address, Handler: handler, ReadHeaderTimeout: 5 * time.Second,
		ReadTimeout: 30 * time.Second, WriteTimeout: 30 * time.Second, IdleTimeout: 30 * time.Second}
}

func openUI() {
	address := "http://" + uiAddress
	if runtime.GOOS == "windows" {
		exec.Command("rundll32.exe", "url.dll,FileProtocolHandler", address).Start()
	} else {
		exec.Command("xdg-open", address).Start()
	}
	fmt.Println("DeviceShare:", address)
}

func main() {
	relayOnly := flag.Bool("relay-only", false, "Run the encrypted mailbox without a desktop UI")
	listen := flag.String("listen", ":"+relayPort, "Relay listen address")
	publicRelay := flag.String("relay", "", "HTTPS relay origin to show as the pairing default")
	browser := flag.Bool("browser", true, "Open the local UI in the default browser")
	flag.Parse()
	if *relayOnly {
		log.Fatal(server(*listen, newMailbox()).ListenAndServe())
	}
	local, err := net.Listen("tcp", uiAddress)
	if err != nil {
		client := &http.Client{Timeout: time.Second}
		if response, check := client.Get("http://" + uiAddress + "/api/default"); check == nil {
			response.Body.Close()
			if response.StatusCode == http.StatusOK && response.Header.Get("X-DeviceShare-UI") == "1" {
				if *browser {
					openUI()
				}
				return
			}
		}
		log.Fatal(err)
	}
	defaultRelay := *publicRelay
	if defaultRelay == "" {
		lan, err := net.Listen("tcp", *listen)
		if err != nil {
			log.Fatal(err)
		}
		go server(*listen, newMailbox()).Serve(lan)
		if ip := localIP(); ip != "" {
			defaultRelay = "http://" + net.JoinHostPort(ip, fmt.Sprint(lan.Addr().(*net.TCPAddr).Port))
		}
	}
	stop := make(chan struct{}, 1)
	desktop := server(uiAddress, ui(defaultRelay, stop))
	go func() {
		if err := desktop.Serve(local); err != nil && !errors.Is(err, http.ErrServerClosed) {
			log.Fatal(err)
		}
	}()
	if *browser {
		openUI()
	}
	<-stop
	ctx, cancel := context.WithTimeout(context.Background(), time.Second)
	defer cancel()
	desktop.Shutdown(ctx)
}
