// Command mohazab is a profanity filter CLI and HTTP server, for any stack
// without a native package.
package main

import (
	"encoding/json"
	"flag"
	"fmt"
	"io"
	"log"
	"net/http"
	"os"
	"strings"
	"time"

	mohazab "github.com/akg418/mohazab/packages/go"
)

func main() {
	langs := flag.String("languages", "", "comma-separated codes (default all)")
	min := flag.Int("min-severity", 1, "1 mild, 2 strong, 3 severe")
	quran := flag.Bool("quran", false, "accept words with their exact Quranic vocalisation")
	style := flag.String("mask-style", "full", "full, first, edges, vowels or grawlix")
	addr := flag.String("addr", ":8080", "listen address for serve")
	flag.Usage = func() {
		fmt.Fprintln(os.Stderr, "usage: mohazab [flags] check|censor|serve [text]\nText is read from stdin when omitted. check exits 1 on profanity.")
		flag.PrintDefaults()
	}
	flag.Parse()
	opt := mohazab.Options{MinSeverity: *min, Quran: *quran, MaskStyle: *style}
	if *langs != "" {
		opt.Languages = strings.Split(*langs, ",")
	}
	f, err := mohazab.New(opt)
	if err != nil {
		fail(err)
	}
	text := func() string {
		if flag.NArg() > 1 {
			return strings.Join(flag.Args()[1:], " ")
		}
		b, err := io.ReadAll(os.Stdin)
		if err != nil {
			fail(err)
		}
		return string(b)
	}
	switch flag.Arg(0) {
	case "check":
		matches := f.Find(text())
		for _, m := range matches {
			fmt.Printf("%s\t%s\t%d\n", m.Match, m.Language, m.Severity)
		}
		if len(matches) > 0 {
			os.Exit(1)
		}
	case "censor":
		fmt.Print(f.Censor(text()))
	case "serve":
		log.Printf("listening on %s", *addr)
		srv := &http.Server{Addr: *addr, Handler: handler(f), ReadTimeout: 10 * time.Second, WriteTimeout: 30 * time.Second}
		log.Fatal(srv.ListenAndServe())
	default:
		flag.Usage()
		os.Exit(2)
	}
}

func fail(err error) {
	fmt.Fprintln(os.Stderr, err)
	os.Exit(2)
}

func handler(f *mohazab.Filter) http.Handler {
	mux := http.NewServeMux()
	reply := func(w http.ResponseWriter, v any) {
		w.Header().Set("Content-Type", "application/json; charset=utf-8")
		_ = json.NewEncoder(w).Encode(v)
	}
	mux.HandleFunc("POST /check", func(w http.ResponseWriter, r *http.Request) {
		var in struct{ Text string }
		if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 1<<18)).Decode(&in); err != nil {
			http.Error(w, `{"error":"expected JSON {\"text\": \"...\"} up to 256 KB"}`, http.StatusBadRequest)
			return
		}
		matches := f.Find(in.Text)
		if matches == nil {
			matches = []mohazab.Match{}
		}
		reply(w, map[string]any{"profane": len(matches) > 0, "censored": f.Censor(in.Text), "matches": matches})
	})
	mux.HandleFunc("GET /languages", func(w http.ResponseWriter, _ *http.Request) { reply(w, mohazab.Languages()) })
	mux.HandleFunc("GET /healthz", func(w http.ResponseWriter, _ *http.Request) { reply(w, map[string]bool{"ok": true}) })
	return mux
}
