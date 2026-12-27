package mohazab

import (
	"encoding/json"
	"math"
	"os"
	"reflect"
	"strings"
	"sync"
	"testing"
	"time"
)

func TestConformance(t *testing.T) {
	raw, err := os.ReadFile("../../spec/conformance.json")
	if err != nil {
		t.Fatal(err)
	}
	var cases [][2]any
	if err := json.Unmarshal(raw, &cases); err != nil {
		t.Fatal(err)
	}
	for _, c := range cases {
		got := []any{}
		for _, m := range Find(c[0].(string)) {
			got = append(got, []any{m.Word, m.Match, m.Language, float64(m.Severity), m.Category, m.Directed})
		}
		if !reflect.DeepEqual(got, c[1]) {
			t.Errorf("%q: got %v, want %v", c[0], got, c[1])
		}
	}
}

func TestOptionCases(t *testing.T) {
	raw, err := os.ReadFile("../../spec/options.json")
	if err != nil {
		t.Fatal(err)
	}
	var rows [][]json.RawMessage
	if err := json.Unmarshal(raw, &rows); err != nil {
		t.Fatal(err)
	}
	for _, r := range rows {
		var o Options
		var text, masked string
		var want []any
		for i, v := range []any{&o, &text, &want, &masked} {
			if err := json.Unmarshal(r[i], v); err != nil {
				t.Fatal(err)
			}
		}
		f, err := New(o)
		if err != nil {
			t.Fatal(err)
		}
		got := []any{}
		for _, m := range f.Find(text) {
			got = append(got, []any{m.Word, m.Match, m.Language, float64(m.Severity), m.Category, m.Directed})
		}
		if !reflect.DeepEqual(got, want) || f.Censor(text) != masked {
			t.Errorf("%s %q: got %v %q, want %v %q", r[0], text, got, f.Censor(text), want, masked)
		}
	}
	if _, err := New(Options{Categories: []string{"xx"}}); err == nil {
		t.Error("unknown category accepted")
	}
}

func TestTimeGrowsLinearly(t *testing.T) {
	f, _ := New(Options{})
	for _, s := range []string{"b ", "و ", "草", "a"} {
		spent := func(n int) time.Duration {
			best, text := time.Hour, strings.Repeat(s, n)
			for range 3 {
				start := time.Now()
				f.Find(text)
				best = min(best, time.Since(start))
			}
			return best
		}
		spent(1000)
		ratio := 99.0 // 8 when linear, 64 when quadratic; a busy machine gets more tries
		for i := 0; i < 5 && ratio > 24; i++ {
			ratio = float64(spent(16000)) / float64(spent(2000))
		}
		if ratio > 24 {
			t.Errorf("%q: %v", s, ratio)
		}
	}
}

func TestScore(t *testing.T) {
	raw, err := os.ReadFile("../../spec/scores.json")
	if err != nil {
		t.Fatal(err)
	}
	var rows [][2]any
	if err := json.Unmarshal(raw, &rows); err != nil {
		t.Fatal(err)
	}
	for _, r := range rows {
		if got := Score(r[0].(string)); math.Abs(got-r[1].(float64)) > 1e-3 {
			t.Errorf("%q: got %v, want %v", r[0], got, r[1])
		}
	}
}

func TestConcurrent(t *testing.T) {
	var wg sync.WaitGroup
	for range 16 {
		wg.Add(1)
		go func() {
			defer wg.Done()
			for range 200 {
				if !Check("you f.u.c.k") || Check("a quiet classic evening") {
					t.Error("wrong result")
				}
			}
		}()
	}
	wg.Wait()
}

func TestOptions(t *testing.T) {
	check := func(o Options, text string, want bool) {
		t.Helper()
		f, err := New(o)
		if err != nil {
			t.Fatal(err)
		}
		if f.Check(text) != want {
			t.Errorf("%+v %q: want %v", o, text, want)
		}
	}
	check(Options{Languages: []string{"ar"}}, "fuck", false)
	check(Options{Languages: []string{"tr"}}, "bok", true)
	check(Options{}, "bok", false)
	check(Options{MinSeverity: 3}, "damn", false)
	check(Options{Words: []string{"foobar"}}, "f00bar", true)
	check(Options{Allow: []string{"damn"}}, "damn", false)
	if _, err := New(Options{Languages: []string{"xx"}}); err == nil {
		t.Error("unknown language accepted")
	}
	if got := Censor("what the fuck \xff"); got != "what the **** \xff" {
		t.Errorf("got %q", got)
	}
}
