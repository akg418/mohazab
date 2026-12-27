// Command mohazab is a profanity filter CLI and HTTP server, for any stack
// without a native package.
package main

import (
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"io"
	"log"
	"net/http"
	"os"
	"strings"
	"time"
	"unicode/utf8"

	mohazab "github.com/akg418/mohazab/packages/go"
)

func main() {
	langs := flag.String("languages", "", "comma-separated codes (default all)")
	min := flag.Int("min-severity", 1, "1 mild, 2 strong, 3 severe")
	quran := flag.Bool("quran", false, "accept words with their exact Quranic vocalisation")
	categories := flag.String("categories", "", "comma-separated kinds to flag: hate, religion, threat, sexual, vulgar, insult (default all)")
	html := flag.Bool("html", false, "read through HTML tags and character references")
	style := flag.String("mask-style", "full", "full, first, edges, vowels or grawlix")
	maxLen := flag.Int("max-length", 20000, "serve: most characters per request; longer text gets 413")
	addr := flag.String("addr", ":8080", "listen address for serve")
	flag.Usage = func() {
		fmt.Fprintln(os.Stderr, "usage: mohazab [flags] check|censor|score|serve [text]\nText is read from stdin when omitted. check exits 1 on profanity.")
		flag.PrintDefaults()
	}
	flag.Parse()
	opt := mohazab.Options{MinSeverity: *min, Quran: *quran, MaskStyle: *style, HTML: *html}
	if *categories != "" {
		opt.Categories = strings.Split(*categories, ",")
	}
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
			fmt.Printf("%s\t%s\t%d\t%s\n", m.Match, m.Language, m.Severity, m.Category)
		}
		if len(matches) > 0 {
			os.Exit(1)
		}
	case "censor":
		fmt.Print(f.Censor(text()))
	case "score":
		fmt.Println(mohazab.Score(text()))
	case "serve":
		log.Printf("listening on %s", *addr)
		srv := &http.Server{Addr: *addr, Handler: handler(f, *maxLen), ReadTimeout: 10 * time.Second, WriteTimeout: 30 * time.Second}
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

func handler(f *mohazab.Filter, maxLen int) http.Handler {
	mux := http.NewServeMux()
	limit := max(1<<16, int64(maxLen)*12) // a JSON \\u escaped character takes up to 12 bytes
	reply := func(w http.ResponseWriter, v any) {
		w.Header().Set("Content-Type", "application/json; charset=utf-8")
		_ = json.NewEncoder(w).Encode(v)
	}
	tooLong := func(w http.ResponseWriter) {
		http.Error(w, fmt.Sprintf(`{"error":"text is longer than %d characters"}`, maxLen), http.StatusRequestEntityTooLarge)
	}
	mux.HandleFunc("POST /check", func(w http.ResponseWriter, r *http.Request) {
		var in struct{ Text string }
		if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, limit)).Decode(&in); err != nil {
			if tooBig := new(http.MaxBytesError); errors.As(err, &tooBig) {
				tooLong(w)
				return
			}
			http.Error(w, `{"error":"expected JSON {\"text\": \"...\"}"}`, http.StatusBadRequest)
			return
		}
		if utf8.RuneCountInString(in.Text) > maxLen {
			tooLong(w)
			return
		}
		matches := []mohazab.Match{}
		censored := f.Replace(in.Text, func(m mohazab.Match) string {
			matches = append(matches, m)
			return f.Mask(m)
		})
		reply(w, map[string]any{"profane": len(matches) > 0, "censored": censored, "matches": matches, "score": mohazab.Score(in.Text)})
	})
	mux.HandleFunc("GET /languages", func(w http.ResponseWriter, _ *http.Request) { reply(w, mohazab.Languages()) })
	mux.HandleFunc("GET /healthz", func(w http.ResponseWriter, _ *http.Request) { reply(w, map[string]bool{"ok": true}) })
	return mux
}
