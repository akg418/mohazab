package mohazab

import (
	"encoding/json"
	"os"
	"reflect"
	"testing"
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
			got = append(got, []any{m.Word, m.Match, m.Language, float64(m.Severity)})
		}
		if !reflect.DeepEqual(got, c[1]) {
			t.Errorf("%q: got %v, want %v", c[0], got, c[1])
		}
	}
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
