package mohazab

import (
	_ "embed"
	"encoding/binary"
	"math"
	"regexp"
)

//go:embed score.bin
var model []byte

var noise = regexp.MustCompile(`https?://[^ \t\r\n]+|@[^ \t\r\n]+|&[a-zA-Z0-9]+;`)

const (
	maxWords   = 300
	maxLetters = 40
)

func scoreWords(text string) (words [][]rune) {
	var word []rune
	for _, u := range append(scan(noise.ReplaceAllString(text, " "), false), unit{}) {
		n := len(word)
		if !u.w {
			if n > 0 {
				words = append(words, word)
			}
			if len(words) == maxWords {
				break
			}
			word = nil
		} else if n < maxLetters && !(n > 1 && word[n-1] == u.c && word[n-2] == u.c) {
			word = append(word, u.c)
		}
	}
	return
}

// Score estimates how likely a reader is to find the text offensive, 0 to 1.
// It covers Arabic and English only. See spec/SCORE.md in the repository.
func Score(text string) float64 {
	words := scoreWords(text)
	if len(words) == 0 {
		return 0
	}
	seen := map[uint32]bool{}
	add := func(parts ...[]rune) {
		h := uint32(2166136261)
		for _, p := range parts {
			for _, c := range p {
				h = (h ^ uint32(c)) * 16777619
			}
		}
		seen[h>>16] = true
	}
	for k, w := range words {
		y := append(append([]rune{'<'}, w...), '>')
		for n := 2; n <= 5; n++ {
			for i := 0; i+n <= len(y); i++ {
				add(y[i : i+n])
			}
		}
		add([]rune{'='}, w)
		if k > 0 {
			add(words[k-1], []rune{' '}, w)
		}
	}
	sum := 0
	for h := range seen {
		sum += int(int8(model[16+h]))
	}
	number := func(at int) float64 { return math.Float64frombits(binary.LittleEndian.Uint64(model[at:])) }
	p := 1 / (1 + math.Exp(-(number(8) + number(0)*float64(sum)/math.Sqrt(float64(len(seen))))))
	return math.Floor(p*1e4+0.5) / 1e4
}
