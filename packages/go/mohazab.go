// Package mohazab is a multilingual, evasion-resistant profanity filter.
// Algorithm: spec/ALGORITHM.md in the repository.
package mohazab

import (
	_ "embed"
	"encoding/json"
	"fmt"
	"regexp"
	"runtime"
	"sort"
	"strconv"
	"strings"
	"sync"
	"unicode/utf8"
)

//go:embed data.json
var rawData []byte

const space = ' '

const (
	strongWild = "*#@^&%×○〇●"
	weakWild   = "_-•.'’" // one vowel only, unless doubled: b-stard, b--tard
	inner      = "#(<{|"  // stand for a letter only inside a word
	grawlix    = "@#$%&!"
	maxWild    = 3 // these two keep hostile input linear
	maxHops    = 3
	longestCue = 8
)

type language struct {
	Code  string   `json:"code"`
	Name  string   `json:"name"`
	Pre   []string `json:"pre"`
	Suf   []string `json:"suf"`
	You   []string `json:"you"`
	Words []string `json:"words"`
	Allow []string `json:"allow"`
}

var (
	drop, sep [][2]rune
	folds     = map[rune][]rune{}
	alts      = map[rune]string{}
	homo      = map[rune]string{}
	langs     []language
	quran     = map[string]bool{}
)

func init() {
	var d struct {
		Fold  map[string]string `json:"fold"`
		Drop  [][2]rune         `json:"drop"`
		Sep   [][2]rune         `json:"sep"`
		Alts  map[string]string `json:"alts"`
		Homo  map[string]string `json:"homo"`
		Quran []string          `json:"quran"`
		Langs []language        `json:"langs"`
	}
	if err := json.Unmarshal(rawData, &d); err != nil {
		panic("mohazab: corrupt data: " + err.Error())
	}
	drop, sep, langs = d.Drop, d.Sep, d.Langs
	for _, w := range d.Quran {
		quran[w] = true
	}
	for to, from := range d.Fold {
		for _, c := range from {
			folds[c] = []rune(to)
		}
	}
	first := func(s string) rune { r, _ := utf8.DecodeRuneInString(s); return r }
	for k, v := range d.Alts {
		alts[first(k)] = v
	}
	for a, b := range d.Homo {
		homo[first(a)] += b
		homo[first(b)] += a
	}
}

func in(n rune, ranges [][2]rune) bool {
	i := sort.Search(len(ranges), func(i int) bool { return ranges[i][1] >= n })
	return i < len(ranges) && ranges[i][0] <= n
}

func isDigit(c rune) bool { return c >= '0' && c <= '9' }
func isWord(c rune) bool {
	if c < 128 {
		return isDigit(c) || c >= 'a' && c <= 'z'
	}
	return !in(c, sep)
}
func isCJK(c rune) bool { return c >= 0x2e80 || c >= 0xe00 && c < 0xe80 }
func isBlank(c rune) bool {
	return strings.ContainsRune(" \n\t\r\u00a0\u3000'\u2019", c) || c >= 0x2000 && c <= 0x200a
}
func script(n rune) rune {
	switch {
	case n < 0x370:
		return 1
	case n < 0x400:
		return 2
	case n < 0x530:
		return 3
	case n < 0x590:
		return 4
	case n < 0x600:
		return 5
	case n < 0x900:
		return 6
	case n < 0x1e00:
		return 7 + n>>7
	case n < 0x2000:
		return 1
	}
	return 0
}

type unit struct {
	c          rune
	s, e, run  int
	w, up, low bool
	key        rune // what the prefilter reads: the letter, a space for a gap, or 0 for symbols only the full search understands
}

func keyOf(c rune, word bool) rune {
	if word {
		return c
	}
	if _, ok := alts[c]; ok || c >= 0x1f000 || strings.ContainsRune(strongWild, c) || strings.ContainsRune(weakWild, c) {
		return 0
	}
	return space
}

var (
	entity = regexp.MustCompile(`^&(?:#([0-9]{1,7})|#[xX]([0-9a-fA-F]{1,6})|(amp|lt|gt|quot|nbsp|shy|zwnj));?`)
	named  = map[string]rune{"amp": '&', "lt": '<', "gt": '>', "quot": '"', "nbsp": ' ', "shy": 0xad, "zwnj": 0x200c}
	tag    = regexp.MustCompile(`^<(?:!--|/?([a-zA-Z][a-zA-Z0-9]{0,20}))[^<>]{0,300}>`)
	// Tags that do not break a word: f<b>oo</b>. Any other tag separates words.
	inline = " a abbr b bdi bdo big code del em font i ins kbd mark s small span strike strong sub sup tt u wbr "
)

// markup reads the tag or character reference that starts s: its length and
// the character it stands for. The length is 0 if there is none.
func markup(s string) (int, rune) {
	if s[0] == '<' {
		m := tag.FindStringSubmatch(s)
		if m == nil {
			return 0, 0
		}
		if m[1] == "" || strings.Contains(inline, " "+strings.ToLower(m[1])+" ") {
			return len(m[0]), 0x200b
		}
		return len(m[0]), '\n'
	}
	m := entity.FindStringSubmatch(s)
	if m == nil {
		return 0, 0
	}
	if m[3] != "" {
		return len(m[0]), named[m[3]]
	}
	digits, base := m[1], 10
	if digits == "" {
		digits, base = m[2], 16
	}
	n, _ := strconv.ParseInt(digits, base, 32)
	if n < 1 || !utf8.ValidRune(rune(n)) {
		return 0, 0
	}
	return len(m[0]), rune(n)
}

func scan(text string, html bool) []unit {
	units := make([]unit, 0, len(text))
	for i, size := 0, 0; i < len(text); i += size {
		ch := rune(text[i])
		size = 1
		if ch >= 128 {
			ch, size = utf8.DecodeRuneInString(text[i:])
		}
		if html && (ch == '<' || ch == '&') {
			if n, c := markup(text[i:]); n > 0 {
				ch, size = c, n
			}
		}
		if ch >= 128 && in(ch, drop) {
			// Vowel marks and tatweel belong to the letter before them, so that masking covers them.
			if n := len(units); n > 0 && units[n-1].e == i && (ch >= 0x300 && ch < 0x370 || ch >= 0x591 && ch < 0x6ee) {
				units[n-1].e = i + size
			}
			continue
		}
		u := unit{c: ch, s: i, e: i + size, up: ch >= 'A' && ch <= 'Z', low: ch >= 'a' && ch <= 'z'}
		if f, ok := folds[ch]; ok {
			for _, c := range f {
				u.c, u.w = c, isWord(c)
				u.key = keyOf(c, u.w)
				units = append(units, u)
			}
		} else {
			u.w = isWord(ch)
			u.key = keyOf(ch, u.w)
			units = append(units, u)
		}
	}
	for k := len(units) - 1; k >= 0; k-- {
		if k+1 < len(units) && units[k+1].c == units[k].c {
			units[k].run = units[k+1].run
		} else {
			units[k].run = k + 1
		}
	}
	return units
}

// starter reports whether a symbol can begin or join a word as a letter.
func starter(c rune) bool {
	_, ok := alts[c]
	return ok && !strings.ContainsRune(inner, c)
}

func fold(s string) string {
	var b strings.Builder
	for _, u := range scan(s, false) {
		if u.w || starter(u.c) {
			b.WriteRune(u.c)
		} else {
			b.WriteRune(space)
		}
	}
	return strings.Join(strings.Fields(b.String()), " ")
}

type entry struct {
	word, lang, strict, category  string
	left, right, exact, cjk, wide bool
	len, severity, order          int
	pre, suf                      []string
}

type node struct {
	next    map[rune]*node
	entries []*entry
}

// The prefilter is a lazily built DFA over the tries, as in RE2. It follows a
// superset of the matcher's moves, so a dead state proves that no word starts
// here and skips the search.
type dfa struct {
	known        map[string]*dstate
	inside, both *dstate
}

type dstate struct {
	nodes []reached
	next  map[rune]*dstate
}

// reached is a trie node and the letters that may have led to it.
type reached struct {
	n    *node
	last string
}

const (
	maxStates = 10000
	lookahead = 64 // then leave it to the search, whose steps are bounded: keeps run time linear
)

var dead, found = &dstate{}, &dstate{}

func newState(nodes ...reached) *dstate { return &dstate{nodes, map[rune]*dstate{}} }

func (d *dfa) advance(s *dstate, c rune) *dstate {
	var nodes []reached
	put := func(n *node, last rune) {
		for i := range nodes {
			if nodes[i].n == n {
				if last != 0 && !strings.ContainsRune(nodes[i].last, last) {
					nodes[i].last += string(last)
				}
				return
			}
		}
		r := reached{n: n}
		if last != 0 {
			r.last = string(last)
		}
		nodes = append(nodes, r)
	}
	for _, r := range s.nodes {
		sp := r.n.next[space]
		if c == space {
			if r.last == "" {
				put(r.n, 0)
			}
			for _, l := range r.last {
				put(r.n, l)
			}
			if sp != nil {
				put(sp, space)
			}
			continue
		}
		alt := alts[c]
		read := func(a rune) {
			if t := r.n.next[a]; t != nil {
				put(t, a)
			}
			if sp != nil && sp.next[a] != nil {
				put(sp.next[a], a)
			}
		}
		read(c)
		for _, a := range alt {
			read(a)
		}
		for _, a := range homo[c] {
			read(a)
		}
		for _, l := range r.last {
			if l == c || strings.ContainsRune(alt, l) {
				put(r.n, l)
			}
		}
	}
	if len(nodes) == 0 {
		return dead
	}
	var key strings.Builder
	for _, r := range nodes {
		if len(r.n.entries) > 0 {
			return found
		}
		fmt.Fprintf(&key, "%p%s ", r.n, r.last)
	}
	t := d.known[key.String()]
	if t == nil {
		t = newState(nodes...)
		d.known[key.String()] = t
	}
	return t
}

// possible reports whether a word may begin at u[from].
func (d *dfa) possible(u []unit, from int, bounded bool) bool {
	s := d.inside
	if bounded {
		s = d.both
	}
	for i := from; i < len(u); i++ {
		c := u[i].key
		if c == 0 || i-from == lookahead {
			return true
		}
		t := s.next[c]
		if t == nil {
			t = d.advance(s, c)
			s.next[c] = t
		}
		if t == found {
			return true
		}
		if t == dead {
			return false
		}
		s = t
	}
	return false
}

// borrow returns a prefilter no other goroutine is using.
func (f *Filter) borrow() *dfa {
	select {
	case d := <-f.idle:
		if len(d.known) <= maxStates {
			return d
		}
	default:
	}
	return &dfa{map[string]*dstate{}, newState(reached{n: f.inside}), newState(reached{n: f.inside}, reached{n: f.root})}
}

func (f *Filter) giveBack(d *dfa) {
	select {
	case f.idle <- d:
	default:
	}
}

// directed reports whether a second-person word is next to u[a:b]: up to 3
// words before, 2 after, or inside.
func directed(u []unit, a, b int, cues map[string]bool) bool {
	if len(cues) == 0 {
		return false
	}
	near := func(i, step, words int) bool {
		ok := func(word bool) bool { return i >= 0 && i < len(u) && u[i].w == word }
		for ; words > 0; words-- {
			for gap := 0; ok(false); i += step {
				if gap++; gap > longestCue {
					return false
				}
			}
			var word []rune
			for ; ok(true); i += step {
				if len(word) == longestCue {
					return false
				}
				word = append(word, u[i].c)
			}
			if step < 0 {
				for x, y := 0, len(word)-1; x < y; x, y = x+1, y-1 {
					word[x], word[y] = word[y], word[x]
				}
			}
			if cues[string(word)] {
				return true
			}
		}
		return false
	}
	if near(a-1, -1, 3) || near(b, 1, 2) {
		return true
	}
	var word []rune
	for i := a; i <= b; i++ {
		if i < b && u[i].w {
			word = append(word, u[i].c)
		} else if cues[string(word)] {
			return true
		} else {
			word = word[:0]
		}
	}
	return false
}

func newNode() *node { return &node{next: map[rune]*node{}} }

func insert(root *node, raw string, e entry) {
	s := strings.TrimSpace(raw)
	if strings.HasPrefix(s, "=") {
		s, e.exact = s[1:], true
	}
	e.left, e.right = !strings.HasPrefix(s, "*"), !strings.HasSuffix(s, "*")
	e.word = strings.TrimSuffix(strings.TrimPrefix(s, "*"), "*")
	e.strict = strings.ToLower(e.word)
	chars := fold(e.word)
	if chars == "" {
		return
	}
	n := root
	for _, c := range chars {
		if n.next[c] == nil {
			n.next[c] = newNode()
		}
		n = n.next[c]
		if c != space {
			e.len++
		}
		e.cjk = e.cjk || isCJK(c)
		e.wide = e.wide || c >= 128
	}
	n.entries = append(n.entries, &e)
}

func edge(u []unit, a, b int) bool {
	if a < 0 || b >= len(u) {
		return true
	}
	x, y := &u[a], &u[b]
	if !x.w || !y.w || isDigit(x.c) != isDigit(y.c) || x.low && y.up {
		return true
	}
	return !isDigit(x.c) && script(x.c) != script(y.c)
}

func slice(text string, u []unit, a, b int) string {
	return strings.ToLower(text[u[a].s:u[b-1].e])
}

// quranWord returns the whole vocalised word around units a..b, without
// tatweel and pause marks.
func quranWord(text string, u []unit, a, b int) string {
	// No word in the Quran is near this long; the limit keeps run time linear.
	first, last := max(0, a-40), min(len(u), b+40)
	for a > first && u[a-1].w {
		a--
	}
	for b < last && u[b].w {
		b++
	}
	end := len(text)
	if b < len(u) {
		end = u[b].s
	}
	word := []rune(strings.TrimSpace(strings.Map(func(r rune) rune {
		if r == 0x640 || r >= 0x6d6 && r <= 0x6dc {
			return -1
		}
		return r
	}, text[u[a].s:end])))
	mark := func(r rune) bool { return r >= 0x64b && r <= 0x65f || r == 0x670 }
	for i := 1; i < len(word); i++ { // order the marks on each letter
		for k := i; k > 0 && mark(word[k]) && mark(word[k-1]) && word[k] < word[k-1]; k-- {
			word[k], word[k-1] = word[k-1], word[k]
		}
	}
	return string(word)
}

// Match is one piece of profanity. Start and End are byte offsets.
type Match struct {
	Word     string `json:"word"`
	Match    string `json:"match"`
	Language string `json:"language"`
	Severity int    `json:"severity"`
	Category string `json:"category"` // hate, religion, threat, sexual, vulgar, insult, or custom for a word you added
	Directed bool   `json:"directed"` // a second-person word (you, يا, tú) is next to it; false for languages without such a list
	Start    int    `json:"start"`
	End      int    `json:"end"`
}

// Options configures a Filter. The zero value enables every language.
type Options struct {
	Languages   []string // nil = all
	Words       []string // extra words: "word", "word*" (prefix), "*word*" (anywhere)
	Allow       []string // never flagged, same notation
	MinSeverity int      // 1 mild, 2 strong, 3 severe
	Mask        string   // default "*"; longer strings replace the whole match
	MaskStyle   string   // full (default), first, edges, vowels or grawlix
	Quran       bool     // accept words written with the exact vocalisation they have in the Quran
	Categories  []string // only flag these kinds, and your own words; nil = all
	HTML        bool     // read through tags and character references
}

// Filter is safe for concurrent use once configured.
type Filter struct {
	root, allow *node // root: words that must start at a word boundary
	inside      *node // *words* that may start anywhere
	prefixes    map[string]bool
	min, order  int
	mask, style string
	quran, html bool
	cues        map[string]map[string]bool
	idle        chan *dfa
}

var kinds = map[byte]string{'h': "hate", 'r': "religion", 't': "threat", 's': "sexual", 'v': "vulgar", 'i': "insult"}

// New builds a filter. It fails on an unknown language code.
func New(o Options) (*Filter, error) {
	f := &Filter{root: newNode(), inside: newNode(), allow: newNode(), prefixes: map[string]bool{}, min: o.MinSeverity, mask: o.Mask, style: o.MaskStyle, quran: o.Quran, html: o.HTML, cues: map[string]map[string]bool{"custom": {}}, idle: make(chan *dfa, runtime.GOMAXPROCS(0))}
	wanted := map[string]bool{}
	for _, c := range o.Categories {
		wanted[c] = true
	}
	valid := 0
	for _, k := range kinds {
		if wanted[k] {
			valid++
		}
	}
	if valid != len(wanted) {
		return nil, fmt.Errorf("mohazab: unknown category in %v", o.Categories)
	}
	switch f.style {
	case "", "full", "first", "edges", "vowels", "grawlix":
	default:
		return nil, fmt.Errorf("mohazab: unknown mask style %q", f.style)
	}
	if f.mask == "" {
		f.mask = "*"
	}
	chosen := map[string]bool{}
	for _, c := range o.Languages {
		chosen[c] = true
	}
	known := 0
	for _, l := range langs {
		if o.Languages != nil && !chosen[l.Code] {
			continue
		}
		known++
		f.cues[l.Code] = map[string]bool{}
		for _, s := range l.You {
			f.cues[l.Code][fold(s)] = true
			f.cues["custom"][fold(s)] = true
		}
		pre, suf := make([]string, len(l.Pre)), make([]string, len(l.Suf))
		for i, s := range l.Pre {
			pre[i] = fold(s)
			f.prefixes[pre[i]] = true
		}
		for i, s := range l.Suf {
			suf[i] = fold(s)
		}
		for _, item := range l.Words {
			raw, category := item[2:], kinds[item[1]]
			if int(item[0]-'0') < f.min || o.Categories != nil && !wanted[category] {
				continue
			}
			if raw[0] == '~' {
				if o.Languages == nil {
					continue
				}
				raw = raw[1:]
			}
			insert(f.trie(raw), raw, entry{lang: l.Code, category: category, severity: int(item[0] - '0'), pre: pre, suf: suf, order: f.order})
			f.order++
		}
		for _, raw := range l.Allow {
			insert(f.allow, raw, entry{})
		}
	}
	if o.Languages != nil && known != len(chosen) {
		return nil, fmt.Errorf("mohazab: unknown language in %v", o.Languages)
	}
	return f.Add(o.Words...).Allow(o.Allow...), nil
}

func (f *Filter) trie(raw string) *node {
	if strings.HasPrefix(strings.TrimPrefix(strings.TrimSpace(raw), "="), "*") {
		return f.inside
	}
	return f.root
}

// canStart reports whether i is at a word boundary or right after a known
// prefix. It skips most positions.
func (f *Filter) canStart(u []unit, i int) bool {
	if edge(u, i-1, i) {
		return true
	}
	s := ""
	for k := i - 1; k >= 0 && k >= i-4 && u[k].w; k-- {
		s = string(u[k].c) + s
		if f.prefixes[s] && edge(u, k-1, k) {
			return true
		}
	}
	return false
}

// Add adds words. Not safe to call concurrently with other methods.
func (f *Filter) Add(words ...string) *Filter {
	f.idle = make(chan *dfa, cap(f.idle))
	for _, w := range words {
		insert(f.trie(w), w, entry{lang: "custom", category: "custom", severity: 3, order: f.order})
		f.order++
	}
	return f
}

// Allow exempts words. Not safe to call concurrently with other methods.
func (f *Filter) Allow(words ...string) *Filter {
	for _, w := range words {
		insert(f.allow, w, entry{})
	}
	return f
}

// Check reports whether text contains profanity.
func (f *Filter) Check(text string) bool {
	_, hits := f.hits(text, true)
	return len(hits) > 0
}

type hit struct {
	a, b, severity int
	category       string
	e              *entry
}

// Find returns every match in order.
func (f *Filter) Find(text string) []Match {
	units, hits := f.hits(text, false)
	var out []Match
	for _, h := range hits {
		s, e := units[h.a].s, units[h.b-1].e
		out = append(out, Match{h.e.word, text[s:e], h.e.lang, h.severity, h.category, directed(units, h.a, h.b, f.cues[h.e.lang]), s, e})
	}
	return out
}

func (f *Filter) hits(text string, firstOnly bool) ([]unit, []hit) {
	units := scan(text, f.html)
	pre := f.borrow()
	defer f.giveBack(pre)
	var hits []hit
	var allowed []int
	for i := range units {
		if i > 0 && units[i-1].c == units[i].c && !isCJK(units[i].c) {
			continue
		}
		if !units[i].w && !starter(units[i].c) {
			continue
		}
		if !pre.possible(units, i, true) {
			continue
		}
		bounded := f.canStart(units, i)
		if !bounded && !pre.possible(units, i, false) {
			continue
		}
		m := matcher{f: f, text: text, u: units, from: i}
		m.walk(f.inside, i, 0, state{}, 0)
		if bounded {
			m.walk(f.root, i, 0, state{}, 0)
		}
		if m.best == nil {
			continue
		}
		if allowed == nil {
			allowed = f.allowed(text, units)
		}
		h := hit{i, m.to, m.best.severity, m.best.category, m.best}
		if h.b <= allowed[h.a] {
			continue
		}
		if f.quran && quran[quranWord(text, units, h.a, h.b)] {
			continue
		}
		if firstOnly {
			return units, []hit{h}
		}
		if n := len(hits); n > 0 && h.a < hits[n-1].b {
			hits[n-1].b = max(hits[n-1].b, h.b)
			if h.severity > hits[n-1].severity {
				hits[n-1].severity, hits[n-1].category = h.severity, h.category
			}
		} else {
			hits = append(hits, h)
		}
	}
	return units, hits
}

// Censor masks every match.
func (f *Filter) Censor(text string) string { return f.Replace(text, f.Mask) }

// Mask returns what Censor puts in place of m.
func (f *Filter) Mask(m Match) string {
	if f.style != "grawlix" && utf8.RuneCountInString(f.mask) != 1 {
		return f.mask
	}
	var b strings.Builder
	chars := []rune(m.Match)
	for i, c := range chars {
		if f.style == "grawlix" {
			b.WriteByte(grawlix[i%len(grawlix)])
		} else if f.hides(i, len(chars), c) {
			b.WriteString(f.mask)
		} else {
			b.WriteRune(c)
		}
	}
	return b.String()
}

func (f *Filter) hides(i, n int, c rune) bool {
	switch f.style {
	case "first":
		return i > 0
	case "edges":
		return i > 0 && i < n-1
	case "vowels":
		if t := folds[c]; len(t) == 1 {
			c = t[0]
		}
		return strings.ContainsRune("aeiouاوي", c)
	}
	return true
}

// Replace substitutes every match with fn's result.
func (f *Filter) Replace(text string, fn func(Match) string) string {
	var b strings.Builder
	at := 0
	for _, m := range f.Find(text) {
		b.WriteString(text[at:m.Start])
		b.WriteString(fn(m))
		at = m.End
	}
	b.WriteString(text[at:])
	return b.String()
}

// allowed returns, for each position, the furthest end of an allowed entry that
// starts there or earlier.
func (f *Filter) allowed(text string, u []unit) []int {
	ends, end := make([]int, len(u)), 0
	for i := range u {
		n, j := f.allow, i
		for n != nil {
			for _, e := range n.entries {
				if (!e.left || edge(u, i-1, i)) && (!e.right || edge(u, j-1, j)) && (!e.exact || slice(text, u, i, j) == e.strict) {
					end = max(end, j)
				}
			}
			if j >= len(u) {
				break
			}
			if sp := n.next[space]; sp != nil && !u[j].w {
				for j < len(u) && !u[j].w {
					j++
				}
				n = sp
			} else {
				n = n.next[u[j].c]
				j++
			}
		}
		ends[i] = end
	}
	return ends
}

type state struct {
	native, digits, wild, seps, seg, first, hops                 int
	blank, multi, short, letters, edgeDigit, lastDigit, lastWild bool
}

type matcher struct {
	f        *Filter
	text     string
	u        []unit
	from, to int
	best     *entry
}

func affix(u []unit, list []string) bool {
	for _, s := range list {
		i := 0
		ok := true
		for _, c := range s {
			if i >= len(u) || u[i].c != c {
				ok = false
				break
			}
			i++
		}
		if ok && i == len(u) {
			return true
		}
	}
	return false
}

func (m *matcher) leftOK(e *entry, plain bool) bool {
	if edge(m.u, m.from-1, m.from) {
		return true
	}
	if plain || e.len < 3 {
		return false
	}
	for n := 1; n <= 4 && m.from-n >= 0 && m.u[m.from-n].w; n++ {
		if edge(m.u, m.from-n-1, m.from-n) && affix(m.u[m.from-n:m.from], e.pre) {
			return true
		}
	}
	return false
}

func (m *matcher) rightOK(e *entry, to int, plain bool) bool {
	if edge(m.u, to-1, to) {
		return true
	}
	if plain || e.len < 3 {
		return false
	}
	for n := 1; n <= 4 && to+n <= len(m.u) && m.u[to+n-1].w; n++ {
		if edge(m.u, to+n-1, to+n) && affix(m.u[to:to+n], e.suf) {
			return true
		}
	}
	return false
}

// repeated returns where the word ends if it is only written again and again
// (idiotidiot, احااحا), or 0. Runs count as one letter, and a word that ends as
// it begins may share that letter.
func (m *matcher) repeated(to int) int {
	var word []rune
	for k := m.from; k < to; k++ {
		if c := m.u[k].c; len(word) == 0 || c != word[len(word)-1] {
			word = append(word, c)
		}
	}
	last := len(word) - 1
	if last < 2 {
		return 0
	}
	period, i := last+1, last
	if word[0] == word[last] {
		period = last
	}
	for ; !edge(m.u, to-1, to); to++ {
		if m.u[to].c != m.u[to-1].c {
			if i++; m.u[to].c != word[i%period] {
				return 0
			}
		}
	}
	if i-last >= period { // the last repeat may be cut short
		return to
	}
	return 0
}

func (m *matcher) worse(e *entry, to int) bool {
	b := m.best
	return b != nil && (to < m.to || to == m.to && (e.severity < b.severity || e.severity == b.severity && e.order >= b.order))
}

func (m *matcher) accept(e *entry, to int, st *state) {
	if m.worse(e, to) {
		return
	}
	if e.exact && slice(m.text, m.u, m.from, to) != e.strict {
		return
	}
	if m.u[to-1].c == '!' || st.seps > 0 && st.seg == 0 {
		return
	}
	if st.native < 1 || st.digits > 0 && st.native < 2 {
		return
	}
	if e.len <= 3 && (st.short || st.letters || !e.wide && (st.edgeDigit || st.lastDigit)) {
		return
	}
	if st.wild > 0 && (e.severity < 2 || e.len < 3 || e.len < 4 && !e.wide || st.native < 2 || st.wild > e.len-2 || st.lastWild) {
		return
	}
	if st.seps > 0 {
		// Split in two by a space: only long severe words, both parts 2+ letters.
		split := st.seps == 1 && e.severity == 3 && e.len > 4 && st.first > 1 && st.seg > 1
		if (st.multi || st.seg > 1) && (st.blank && !split || !st.blank && (e.len < 3 || e.len < 4 && !e.wide || e.severity < 2)) {
			return
		}
		if e.len < 2 || e.len < 3 && (!e.cjk || st.blank) {
			return
		}
	}
	loose := st.seps > 0 && !e.cjk
	if (e.left || loose || st.wild > 0) && !m.leftOK(e, loose) {
		return
	}
	if (e.right || loose) && !m.rightOK(e, to, loose) {
		if st.seps > 0 || st.wild > 0 || e.len < 3 {
			return
		}
		if to = m.repeated(to); to == 0 || m.worse(e, to) {
			return
		}
	}
	m.best, m.to = e, to
}

func (m *matcher) walk(n *node, i int, last rune, st state, depth int) {
	if last != space {
		for _, e := range n.entries {
			m.accept(e, i, &st)
		}
	}
	if i >= len(m.u) || depth > 64 {
		return
	}
	u := &m.u[i]
	c := u.c
	next := st
	next.seg++
	next.lastDigit, next.lastWild = false, false
	if sp := n.next[space]; sp != nil {
		j := i
		for j < len(m.u) && !m.u[j].w && j-i < 4 {
			j++
		}
		if j > i || st.native > 0 {
			s := st
			s.seg = 0
			m.walk(sp, j, space, s, depth+1)
		}
	}
	if u.w {
		if t := n.next[c]; t != nil {
			s := next
			s.native++
			m.walk(t, i+1, c, s, depth+1)
		}
	}
	alt, hasAlt := alts[c]
	usable := !strings.ContainsRune(inner, c) || i != m.from && i+1 < len(m.u) && m.u[i+1].w
	for _, a := range alt {
		if !usable {
			break
		}
		if t := n.next[a]; t != nil {
			s := next
			if isDigit(c) {
				s.digits++
				s.edgeDigit = s.edgeDigit || i == m.from
				s.lastDigit = true
			} else if u.w {
				s.letters = true
			}
			m.walk(t, i+1, a, s, depth+1)
		}
	}
	for _, a := range homo[c] {
		if t := n.next[a]; t != nil {
			m.walk(t, i+1, a, next, depth+1)
		}
	}
	if i == m.from {
		return
	}
	if c == last {
		s := st
		if joined := m.u[i-1].c == c; joined {
			s.short = s.short || u.run-i+1 < 3
		} else {
			s.hops++
		}
		if s.hops <= maxHops {
			m.walk(n, u.run, last, s, depth+1)
		}
	} else if hasAlt && last != 0 && st.hops < maxHops && strings.ContainsRune(alt, last) {
		s := st
		s.short = true
		s.hops++
		m.walk(n, i+1, last, s, depth+1)
	}
	if u.w || last == space {
		return
	}
	weak := strings.ContainsRune(weakWild, c) && i+1 < len(m.u) && (m.u[i+1].w || m.u[i+1].c == c)
	twin := m.u[i-1].c == c
	if st.native > 0 && st.wild < maxWild && (strings.ContainsRune(strongWild, c) || c >= 0x1f000 ||
		weak && (twin && st.lastWild || !twin && st.wild == 0)) {
		vowels := weak && !twin && u.run == i+1
		for ch, t := range n.next {
			if ch != space && (!vowels || strings.ContainsRune("aeiou", ch)) {
				s := next
				s.wild++
				s.lastWild = true
				m.walk(t, i+1, ch, s, depth+1)
			}
		}
	}
	j, blank := i, st.blank
	for j < len(m.u) && !m.u[j].w && j-i < 4 {
		if starter(m.u[j].c) {
			break
		}
		blank = blank || isBlank(m.u[j].c)
		j++
	}
	if j > i && j < len(m.u) {
		s := st
		s.seps++
		s.blank = blank
		s.multi = s.multi || s.seg > 1
		if s.first == 0 {
			s.first = s.seg
		}
		s.seg = 0
		m.walk(n, j, last, s, depth+1)
	}
}

// Language is a supported language.
type Language struct {
	Code string `json:"code"`
	Name string `json:"name"`
}

// Languages lists the supported languages.
func Languages() []Language {
	out := make([]Language, len(langs))
	for i, l := range langs {
		out[i] = Language{l.Code, l.Name}
	}
	return out
}

var shared = sync.OnceValue(func() *Filter {
	f, err := New(Options{})
	if err != nil {
		panic(err)
	}
	return f
})

// Check uses a shared filter with every language enabled.
func Check(text string) bool { return shared().Check(text) }

// Find uses a shared filter with every language enabled.
func Find(text string) []Match { return shared().Find(text) }

// Censor uses a shared filter with every language enabled.
func Censor(text string) string { return shared().Censor(text) }
