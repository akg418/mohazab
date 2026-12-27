package main

import (
	"net/http/httptest"
	"strings"
	"testing"

	mohazab "github.com/akg418/mohazab/packages/go"
)

func TestServe(t *testing.T) {
	f, err := mohazab.New(mohazab.Options{})
	if err != nil {
		t.Fatal(err)
	}
	h := handler(f, 50)
	for _, c := range []struct {
		body, want string
		code       int
	}{
		{`{"text":"you idiot"}`, `"censored":"you *****"`, 200},
		{`{"text":"you idiot"}`, `"category":"insult","directed":true`, 200},
		{`{"text":"you idiot"}`, `"score":0.`, 200},
		{`{"text":"hello"}`, `"matches":[]`, 200},
		{`{"text":"` + strings.Repeat("a", 51) + `"}`, "longer than 50", 413},
		{`{"text":"` + strings.Repeat("a", 1<<17) + `"}`, "longer than 50", 413},
		{`nope`, "expected JSON", 400},
	} {
		w := httptest.NewRecorder()
		h.ServeHTTP(w, httptest.NewRequest("POST", "/check", strings.NewReader(c.body)))
		if w.Code != c.code || !strings.Contains(w.Body.String(), c.want) {
			t.Errorf("%.30s: got %d %s", c.body, w.Code, w.Body)
		}
	}
}
