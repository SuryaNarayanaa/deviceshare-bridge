package main

import (
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

func TestMailboxIsolatesRoomsAndRejectsDuplicateIDs(t *testing.T) {
	relay := newMailbox()
	room := strings.Repeat("a", 32)
	other := strings.Repeat("b", 32)
	id := strings.Repeat("c", 32)
	box := strings.Repeat("x", 80)

	request := func(method, path, body string) *httptest.ResponseRecorder {
		out := httptest.NewRecorder()
		relay.ServeHTTP(out, httptest.NewRequest(method, path, strings.NewReader(body)))
		return out
	}
	path := "/mailbox/" + room + "/" + id
	if result := request("POST", path, box); result.Code != http.StatusCreated {
		t.Fatalf("first post: %v", result.Code)
	}
	if result := request("POST", path, box); result.Code != http.StatusConflict {
		t.Fatalf("duplicate post: %v", result.Code)
	}
	if result := request("GET", "/mailbox/"+other+"/"+id, ""); result.Code != http.StatusNotFound {
		t.Fatalf("unauthorized room returned %v", result.Code)
	}
	if result := request("GET", path, ""); result.Code != http.StatusOK || result.Body.String() != box {
		t.Fatalf("box read: %v %q", result.Code, result.Body)
	}
}

func TestProxyOnlyAllowsHTTPSOrPrivateHTTPOrigins(t *testing.T) {
	for _, input := range []string{
		"http://8.8.8.8", "http://localhost", "https://relay.example/path",
		"https://relay.example?foo=bar", "http://user@10.0.0.2", "file:///etc/passwd",
	} {
		if _, err := endpoint(input); err == nil {
			t.Errorf("accepted %q", input)
		}
	}
	for _, input := range []string{"http://10.0.0.2:33457", "https://relay.example"} {
		if _, err := endpoint(input); err != nil {
			t.Errorf("rejected %q: %v", input, err)
		}
	}
}

func TestDesktopRejectsForeignOrigin(t *testing.T) {
	req := httptest.NewRequest("POST", "http://"+uiAddress+"/api/quit", nil)
	req.Header.Set("Origin", "https://example.invalid")
	out := httptest.NewRecorder()
	stop := make(chan struct{}, 1)
	ui("", stop).ServeHTTP(out, req)
	if out.Code != http.StatusForbidden || len(stop) != 0 {
		t.Fatal("foreign site could stop the desktop app")
	}
}
