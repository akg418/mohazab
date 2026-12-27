<?php

declare(strict_types=1);

namespace Mohazab;

/** Multilingual, evasion-resistant profanity filter. Algorithm: spec/ALGORITHM.md. */
final class Mohazab
{
    private const WILD = ['*' => 1, '#' => 1, '@' => 1, '^' => 1, '&' => 1, '%' => 1, '×' => 1, '○' => 1, '〇' => 1, '●' => 1];
    /** One vowel only, unless doubled: b-stard, b--tard. */
    private const WEAK_WILD = ['_' => 1, '-' => 1, '•' => 1, '.' => 1, "'" => 1, '’' => 1];
    /** Stand for a letter only inside a word. */
    private const INNER = ['#' => 1, '(' => 1, '<' => 1, '{' => 1, '|' => 1];
    /** These two keep hostile input linear. */
    private const MAX_WILD = 3;
    private const MAX_HOPS = 3;
    private const LONGEST_CUE = 8;
    private const MAX_STATES = 10000;
    /** Then leave it to the search, whose steps are bounded: keeps run time linear. */
    private const LOOKAHEAD = 64;
    private const CATEGORIES = ['h' => 'hate', 'r' => 'religion', 't' => 'threat', 's' => 'sexual', 'v' => 'vulgar', 'i' => 'insult'];
    private const TAG = '~\G<(?:!--|/?([a-zA-Z][a-zA-Z0-9]{0,20}))[^<>]{0,300}>~u';
    private const ENTITY = '~\G&(?:#([0-9]{1,7})|#[xX]([0-9a-fA-F]{1,6})|(amp|lt|gt|quot|nbsp|shy|zwnj));?~';
    private const NAMED = ['amp' => '&', 'lt' => '<', 'gt' => '>', 'quot' => '"', 'nbsp' => ' ', 'shy' => "\u{ad}", 'zwnj' => "\u{200c}"];
    /** Tags that do not break a word: f<b>oo</b>. Any other tag separates words. */
    private const INLINE = ['a', 'abbr', 'b', 'bdi', 'bdo', 'big', 'code', 'del', 'em', 'font', 'i', 'ins', 'kbd', 'mark', 's', 'small',
        'span', 'strike', 'strong', 'sub', 'sup', 'tt', 'u', 'wbr'];
    private const GRAWLIX = '@#$%&!';
    private const STYLES = ['full', 'first', 'edges', 'vowels', 'grawlix'];
    private const START = ['native' => 0, 'digits' => 0, 'wild' => 0, 'seps' => 0, 'seg' => 0, 'blank' => false,
        'multi' => false, 'short' => false, 'letters' => false, 'edgeDigit' => false, 'lastDigit' => false, 'lastWild' => false,
        'first' => 0, 'hops' => 0];

    /** @var array<string, mixed>|null */
    private static ?array $data = null;
    /** @var array<string, list<string>> */
    private static array $fold = [];
    /** @var array<string, list<string>> */
    private static array $alts = [];
    /** @var array<string, list<string>> */
    private static array $homo = [];
    /** @var array<string, int> */
    private static array $quranWords = [];

    /** Words that must start at a word boundary. */
    private Node $root;
    /** *Words* that may start anywhere. */
    private Node $inside;
    /** @var array<string, true> */
    private array $prefixes = [];
    private Node $allow;
    /** @var array<string, array<string, true>> second-person words by language */
    private array $cues = ['custom' => []];
    /** @var array{State, State}|null prefilter start states: *words* only, and every word */
    private ?array $dfa = null;
    /** @var array<string, State> */
    private array $known = [];
    private static State $dead;
    private static State $hit;
    private int $order = 0;
    private int $from = 0;
    private string $text = '';
    /** @var list<array{c:string,s:int,e:int,w:bool,up:bool,low:bool,run:int}> */
    private array $units = [];
    /** @var array{int, array<string, mixed>}|null */
    private ?array $best = null;

    /**
     * @param list<string>|null $languages null enables every language
     * @param list<string> $words extra words: "word", "word*" (prefix), "*word*" (anywhere)
     * @param list<string> $allow never flagged, same notation
     * @param string $maskStyle full, first, edges, vowels or grawlix
     * @param bool $quran accept words written with the exact vocalisation they have in the Quran
     * @param list<string>|null $categories only flag these kinds, and your own words; null = all
     * @param bool $html read through tags and character references
     */
    public function __construct(
        ?array $languages = null,
        array $words = [],
        array $allow = [],
        private readonly int $minSeverity = 1,
        private readonly string $mask = '*',
        private readonly string $maskStyle = 'full',
        private readonly bool $quran = false,
        ?array $categories = null,
        private readonly bool $html = false,
    ) {
        if (!in_array($maskStyle, self::STYLES, true)) {
            throw new \InvalidArgumentException("Unknown maskStyle: $maskStyle");
        }
        if ($wrong = array_diff($categories ?? [], self::CATEGORIES)) {
            throw new \InvalidArgumentException('Unknown category: ' . implode(', ', $wrong));
        }
        self::load();
        $this->root = new Node();
        $this->inside = new Node();
        $this->allow = new Node();
        $unknown = array_diff($languages ?? [], array_column(self::$data['langs'], 'code'));
        if ($unknown) {
            throw new \InvalidArgumentException('Unknown language: ' . implode(', ', $unknown));
        }
        foreach (self::$data['langs'] as $lang) {
            if ($languages !== null && !in_array($lang['code'], $languages, true)) {
                continue;
            }
            $pre = array_map(self::fold(...), $lang['pre']);
            $suf = array_map(self::fold(...), $lang['suf']);
            $this->prefixes += array_fill_keys($pre, true);
            $this->cues[$lang['code']] = array_fill_keys(array_map(self::fold(...), $lang['you']), true);
            $this->cues['custom'] += $this->cues[$lang['code']];
            foreach ($lang['words'] as $item) {
                $raw = substr($item, 2);
                $category = self::CATEGORIES[$item[1]];
                if ((int) $item[0] < $this->minSeverity || ($categories !== null && !in_array($category, $categories, true))) {
                    continue;
                }
                if ($raw[0] === '~') {
                    if ($languages === null) {
                        continue;
                    }
                    $raw = substr($raw, 1);
                }
                self::insert($this->trie($raw), $raw, ['lang' => $lang['code'], 'category' => $category, 'severity' => (int) $item[0],
                    'pre' => $pre, 'suf' => $suf, 'order' => $this->order++]);
            }
            foreach ($lang['allow'] as $raw) {
                self::insert($this->allow, $raw, []);
            }
        }
        $this->add(...$words);
        $this->allow(...$allow);
    }

    public function add(string ...$words): self
    {
        $this->dfa = null;
        foreach ($words as $raw) {
            self::insert($this->trie($raw), $raw, ['lang' => 'custom', 'category' => 'custom', 'severity' => 3, 'pre' => [], 'suf' => [], 'order' => $this->order++]);
        }
        return $this;
    }

    private function trie(string $raw): Node
    {
        return preg_match('/^\s*=?\*/', $raw) ? $this->inside : $this->root;
    }

    /** At a word boundary, or right after a known prefix. Skips most positions. */
    private function canStart(int $i): bool
    {
        if ($this->edge($i - 1, $i)) {
            return true;
        }
        $s = '';
        for ($k = $i - 1; $k >= 0 && $k >= $i - 4 && $this->units[$k]['w']; $k--) {
            $s = $this->units[$k]['c'] . $s;
            if (isset($this->prefixes[$s]) && $this->edge($k - 1, $k)) {
                return true;
            }
        }
        return false;
    }

    public function allow(string ...$words): self
    {
        foreach ($words as $raw) {
            self::insert($this->allow, $raw, []);
        }
        return $this;
    }

    public function check(string $text): bool
    {
        return $this->hits(mb_scrub($text, 'UTF-8'), true) !== [];
    }

    /** @return list<MatchResult> */
    public function find(string $text): array
    {
        $text = mb_scrub($text, 'UTF-8');
        $hits = $this->hits($text, false);
        $units = $this->units;
        return array_map(function (array $h) use ($units, $text): MatchResult {
            $start = $units[$h[0]]['s'];
            $end = $units[$h[1] - 1]['e'];
            return new MatchResult($h[2]['word'], substr($text, $start, $end - $start), $h[2]['lang'], $h[3], $start, $end,
                $h[4], $this->directed($h[0], $h[1], $this->cues[$h[2]['lang']]));
        }, $hits);
    }

    /** @return list<array{int, int, array<string, mixed>, int, string}> */
    private function hits(string $text, bool $firstOnly): array
    {
        $this->text = $text;
        $this->units = $units = self::scan($text, $this->html);
        $allowed = null;
        $out = [];
        foreach ($units as $i => $u) {
            if ($i && $units[$i - 1]['c'] === $u['c'] && !self::isCjk($u['c'])) {
                continue;
            }
            if (!$u['w'] && !self::starter($u['c'])) {
                continue;
            }
            if (!$this->possible($i, true)) {
                continue;
            }
            $bounded = $this->canStart($i);
            if (!$bounded && !$this->possible($i, false)) {
                continue;
            }
            $this->from = $i;
            $this->best = null;
            $this->walk($this->inside, $i, '', self::START, 0);
            if ($bounded) {
                $this->walk($this->root, $i, '', self::START, 0);
            }
            if (!$this->best) {
                continue;
            }
            $allowed ??= $this->allowed();
            $a = $i;
            [$b, $e] = $this->best;
            if ($b <= $allowed[$a]) {
                continue;
            }
            if ($this->quran && isset(self::$quranWords[$this->quranWord($a, $b)])) {
                continue;
            }
            if ($firstOnly) {
                return [[$a, $b, $e, $e['severity'], $e['category']]];
            }
            $n = count($out) - 1;
            if ($n >= 0 && $a < $out[$n][1]) {
                $out[$n][1] = max($out[$n][1], $b);
                if ($e['severity'] > $out[$n][3]) {
                    $out[$n][3] = $e['severity'];
                    $out[$n][4] = $e['category'];
                }
            } else {
                $out[] = [$a, $b, $e, $e['severity'], $e['category']];
            }
        }
        return $out;
    }

    /**
     * False when no word can begin at $from. The prefilter is a lazily built DFA over the tries, as in RE2. It follows
     * a superset of the matcher's moves, so a dead state proves that no word starts here and skips the search.
     */
    private function possible(int $from, bool $bounded): bool
    {
        if (!$this->dfa || count($this->known) > self::MAX_STATES) {
            $this->known = [];
            $this->dfa = [new State([[$this->inside, []]]), new State([[$this->inside, []], [$this->root, []]])];
        }
        $state = $this->dfa[$bounded ? 1 : 0];
        for ($i = $from, $n = count($this->units); $i < $n; $i++) {
            $c = $this->units[$i]['key'];
            if ($c === null || $i - $from === self::LOOKAHEAD) {
                return true;
            }
            $state = $state->next[$c] ??= $this->advance($state, $c);
            if ($state === self::$hit) {
                return true;
            }
            if ($state === self::$dead) {
                return false;
            }
        }
        return false;
    }

    private function advance(State $state, string $c): State
    {
        $nodes = [];
        $put = static function (Node $node, array $last) use (&$nodes): void {
            $id = spl_object_id($node);
            $nodes[$id] = [$node, ($nodes[$id][1] ?? []) + $last];
        };
        foreach ($state->nodes as [$node, $last]) {
            $space = $node->next[' '] ?? null;
            if ($c === ' ') {
                $put($node, $last);
                if ($space) {
                    $put($space, [' ' => true]);
                }
                continue;
            }
            $alts = self::$alts[$c] ?? [];
            foreach ([$c, ...$alts, ...(self::$homo[$c] ?? [])] as $a) {
                if (isset($node->next[$a])) {
                    $put($node->next[$a], [$a => true]);
                }
                if (isset($space->next[$a])) {
                    $put($space->next[$a], [$a => true]);
                }
            }
            foreach ($last as $l => $_) {
                if ((string) $l === $c || in_array((string) $l, $alts, true)) {
                    $put($node, [$l => true]);
                }
            }
        }
        if (!$nodes) {
            return self::$dead;
        }
        $key = '';
        foreach ($nodes as $id => [$node, $last]) {
            if ($node->entries) {
                return self::$hit;
            }
            $key .= $id . implode('', array_keys($last)) . ' ';
        }
        return $this->known[$key] ??= new State(array_values($nodes));
    }

    /**
     * Is a second-person word next to units $a..$b: up to 3 words before, 2 after, or inside?
     *
     * @param array<string, true> $cues
     */
    private function directed(int $a, int $b, array $cues): bool
    {
        if (!$cues) {
            return false;
        }
        foreach ([[$a - 1, -1, 3], [$b, 1, 2]] as [$i, $step, $words]) {
            for (; $words > 0; $words--) {
                for ($gap = 0; isset($this->units[$i]) && !$this->units[$i]['w']; $i += $step) {
                    if (++$gap > self::LONGEST_CUE) {
                        continue 3;
                    }
                }
                $s = '';
                for ($letters = 0; isset($this->units[$i]) && $this->units[$i]['w']; $i += $step) {
                    if (++$letters > self::LONGEST_CUE) {
                        continue 3;
                    }
                    $s = $step < 0 ? $this->units[$i]['c'] . $s : $s . $this->units[$i]['c'];
                }
                if (isset($cues[$s])) {
                    return true;
                }
            }
        }
        $s = '';
        for ($i = $a; $i <= $b; $i++) {
            if ($i < $b && $this->units[$i]['w']) {
                $s .= $this->units[$i]['c'];
            } elseif (isset($cues[$s])) {
                return true;
            } else {
                $s = '';
            }
        }
        return false;
    }

    /** The whole vocalised word around units a..b, without tatweel and pause marks. */
    private function quranWord(int $a, int $b): string
    {
        $n = count($this->units);
        // No word in the Quran is near this long; the limit keeps run time linear.
        [$first, $last] = [max(0, $a - 40), min($n, $b + 40)];
        while ($a > $first && $this->units[$a - 1]['w']) {
            $a--;
        }
        while ($b < $last && $this->units[$b]['w']) {
            $b++;
        }
        $start = $this->units[$a]['s'];
        $end = $b < $n ? $this->units[$b]['s'] : strlen($this->text);
        $word = trim((string) preg_replace('/[\x{640}\x{6D6}-\x{6DC}]/u', '', substr($this->text, $start, $end - $start)));
        return (string) preg_replace_callback('/[\x{64B}-\x{65F}\x{670}]{2,}/u', static function (array $m): string {
            $marks = mb_str_split($m[0], 1, 'UTF-8');
            sort($marks, SORT_STRING);
            return implode('', $marks);
        }, $word);
    }

    private function hide(string $s, string $mask): string
    {
        $chars = mb_str_split($s, 1, 'UTF-8');
        $n = count($chars);
        if ($this->maskStyle !== 'grawlix' && mb_strlen($mask, 'UTF-8') !== 1) {
            return $mask;
        }
        $out = '';
        foreach ($chars as $i => $c) {
            $out .= match ($this->maskStyle) {
                'grawlix' => self::GRAWLIX[$i % strlen(self::GRAWLIX)],
                'first' => $i > 0 ? $mask : $c,
                'edges' => $i > 0 && $i < $n - 1 ? $mask : $c,
                'vowels' => in_array(self::$fold[$c] ?? [$c], [['a'], ['e'], ['i'], ['o'], ['u'], ['ا'], ['و'], ['ي']], true) ? $mask : $c,
                default => $mask,
            };
        }
        return $out;
    }

    /** @param string|callable(MatchResult): string|null $mask */
    public function censor(string $text, string|callable|null $mask = null): string
    {
        $text = mb_scrub($text, 'UTF-8');
        $mask ??= $this->mask;
        $out = '';
        $at = 0;
        foreach ($this->find($text) as $m) {
            $out .= substr($text, $at, $m->start - $at);
            $out .= is_string($mask) ? $this->hide($m->match, $mask) : $mask($m);
            $at = $m->end;
        }
        return $out . substr($text, $at);
    }

    /** @return list<array{code: string, name: string}> */
    public static function languages(): array
    {
        self::load();
        return array_map(static fn (array $l): array => ['code' => $l['code'], 'name' => $l['name']], self::$data['langs']);
    }

    private static function load(): void
    {
        if (self::$data !== null) {
            return;
        }
        $data = json_decode((string) file_get_contents(__DIR__ . '/../data.json'), true, 512, JSON_THROW_ON_ERROR);
        foreach ($data['fold'] as $to => $from) {
            foreach (mb_str_split((string) $from) as $c) {
                self::$fold[$c] = mb_str_split((string) $to);
            }
        }
        foreach ($data['alts'] as $c => $to) {
            self::$alts[(string) $c] = mb_str_split($to);
        }
        foreach ($data['homo'] as $a => $b) {
            self::$homo[$a][] = $b;
            self::$homo[$b][] = $a;
        }
        self::$quranWords = array_flip($data['quran']);
        self::$dead = new State([]);
        self::$hit = new State([]);
        self::$data = $data;
    }

    /** @param list<array{int, int}> $ranges */
    private static function in(int $n, array $ranges): bool
    {
        $lo = 0;
        $hi = count($ranges) - 1;
        while ($lo <= $hi) {
            $mid = ($lo + $hi) >> 1;
            if ($n < $ranges[$mid][0]) {
                $hi = $mid - 1;
            } elseif ($n > $ranges[$mid][1]) {
                $lo = $mid + 1;
            } else {
                return true;
            }
        }
        return false;
    }

    private static function isDigit(string $c): bool
    {
        return strlen($c) === 1 && $c >= '0' && $c <= '9' && ctype_digit($c);
    }

    private static function isWord(string $c): bool
    {
        if (strlen($c) === 1) {
            return ctype_digit($c) || ctype_lower($c);
        }
        return !self::in(mb_ord($c, 'UTF-8'), self::$data['sep']);
    }

    private static function isCjk(string $c): bool
    {
        if (strlen($c) < 3) {
            return false;
        }
        $n = mb_ord($c, 'UTF-8');
        return $n >= 0x2e80 || ($n >= 0xe00 && $n < 0xe80);
    }

    private static function isBlank(string $c): bool
    {
        $n = mb_ord($c, 'UTF-8');
        return in_array($n, [32, 10, 9, 13, 0xa0, 0x3000, 0x27, 0x2019], true) || ($n >= 0x2000 && $n <= 0x200a);
    }

    /** Can this symbol begin or join a word as a letter? */
    private static function starter(string $c): bool
    {
        return isset(self::$alts[$c]) && !isset(self::INNER[$c]);
    }

    private function slice(int $a, int $b): string
    {
        $start = $this->units[$a]['s'];
        return mb_strtolower(substr($this->text, $start, $this->units[$b - 1]['e'] - $start), 'UTF-8');
    }

    private static function script(string $c): int
    {
        $n = mb_ord($c, 'UTF-8');
        return match (true) {
            $n < 0x370 => 1,
            $n < 0x400 => 2,
            $n < 0x530 => 3,
            $n < 0x590 => 4,
            $n < 0x600 => 5,
            $n < 0x900 => 6,
            $n < 0x1e00 => 7 + ($n >> 7),
            $n < 0x2000 => 1,
            default => 0,
        };
    }

    /**
     * Each character with its byte length, reading through tags and character references.
     *
     * @return iterable<array{string, int}>
     */
    private static function characters(string $text): iterable
    {
        for ($i = 0, $n = strlen($text); $i < $n; $i += $size) {
            $byte = ord($text[$i]);
            $size = $byte < 0x80 ? 1 : ($byte < 0xe0 ? 2 : ($byte < 0xf0 ? 3 : 4));
            $ch = substr($text, $i, $size);
            if ($ch === '<' && preg_match(self::TAG, $text, $m, 0, $i)) {
                $ch = !isset($m[1]) || in_array(strtolower($m[1]), self::INLINE, true) ? "\u{200b}" : "\n";
                $size = strlen($m[0]);
            } elseif ($ch === '&' && preg_match(self::ENTITY, $text, $m, PREG_UNMATCHED_AS_NULL, $i)) {
                $code = $m[1] !== null ? (int) $m[1] : (int) hexdec($m[2] ?? '0');
                $read = isset($m[3]) ? self::NAMED[$m[3]] : ($code > 0 ? mb_chr($code, 'UTF-8') : false);
                if ($read !== false) {
                    $ch = $read;
                    $size = strlen($m[0]);
                }
            }
            yield [$ch, $size];
        }
    }

    /** @internal @return list<array{c:string,s:int,e:int,w:bool,key:?string,up:bool,low:bool,run:int}> */
    public static function scan(string $text, bool $html = false): array
    {
        self::load();
        $units = [];
        $at = 0;
        foreach ($html ? self::characters($text) : mb_str_split($text, 1, 'UTF-8') as $ch) {
            $start = $at;
            [$ch, $size] = $html ? $ch : [$ch, strlen($ch)];
            $at += $size;
            if (strlen($ch) > 1 && self::in($code = mb_ord($ch, 'UTF-8'), self::$data['drop'])) {
                // Vowel marks and tatweel belong to the letter before them, so that masking covers them.
                $n = count($units) - 1;
                if ($n >= 0 && $units[$n]['e'] === $start && (($code >= 0x300 && $code < 0x370) || ($code >= 0x591 && $code < 0x6ee))) {
                    $units[$n]['e'] = $at;
                }
                continue;
            }
            foreach (self::$fold[$ch] ?? [$ch] as $c) {
                $w = self::isWord($c);
                // What the prefilter reads: the letter, a space for a gap, or null for symbols only the full search understands.
                $key = $w ? $c : (isset(self::$alts[$c]) || isset(self::WILD[$c]) || isset(self::WEAK_WILD[$c]) || mb_ord($c, 'UTF-8') >= 0x1f000 ? null : ' ');
                $units[] = ['c' => $c, 's' => $start, 'e' => $at, 'w' => $w, 'key' => $key,
                    'up' => strlen($ch) === 1 && ctype_upper($ch), 'low' => strlen($ch) === 1 && ctype_lower($ch), 'run' => 0];
            }
        }
        for ($k = count($units) - 1; $k >= 0; $k--) {
            $units[$k]['run'] = isset($units[$k + 1]) && $units[$k + 1]['c'] === $units[$k]['c'] ? $units[$k + 1]['run'] : $k + 1;
        }
        return $units;
    }

    private static function fold(string $s): string
    {
        $out = '';
        foreach (self::scan($s) as $u) {
            $out .= $u['w'] || self::starter($u['c']) ? $u['c'] : ' ';
        }
        return trim((string) preg_replace('/ +/', ' ', $out));
    }

    /** @param array<string, mixed> $entry */
    private static function insert(Node $root, string $raw, array $entry): void
    {
        $s = trim($raw);
        $strict = str_starts_with($s, '=');
        if ($strict) {
            $s = substr($s, 1);
        }
        $entry['left'] = !str_starts_with($s, '*');
        $entry['right'] = !str_ends_with($s, '*');
        $word = (string) preg_replace('/^\*|\*$/', '', $s);
        $folded = self::fold($word);
        if ($folded === '') {
            return;
        }
        $node = $root;
        $entry += ['word' => $word, 'strict' => $strict ? mb_strtolower($word, 'UTF-8') : null, 'len' => 0, 'cjk' => false,
            'ascii' => mb_check_encoding($folded, 'ASCII')];
        foreach (mb_str_split($folded, 1, 'UTF-8') as $c) {
            $node = $node->next[$c] ??= new Node();
            $entry['len'] += $c === ' ' ? 0 : 1;
            $entry['cjk'] = $entry['cjk'] || self::isCjk($c);
        }
        $node->entries[] = $entry;
    }

    private function edge(int $a, int $b): bool
    {
        if ($a < 0 || $b >= count($this->units)) {
            return true;
        }
        $x = $this->units[$a];
        $y = $this->units[$b];
        $digit = self::isDigit($x['c']);
        if (!$x['w'] || !$y['w'] || $digit !== self::isDigit($y['c']) || ($x['low'] && $y['up'])) {
            return true;
        }
        return !$digit && self::script($x['c']) !== self::script($y['c']);
    }

    /** @return list<int> for each position, the furthest end of an allowed entry that starts there or earlier */
    private function allowed(): array
    {
        $ends = [];
        $end = 0;
        $n = count($this->units);
        for ($i = 0; $i < $n; $i++) {
            $node = $this->allow;
            $j = $i;
            while ($node) {
                foreach ($node->entries as $e) {
                    if ((!$e['left'] || $this->edge($i - 1, $i)) && (!$e['right'] || $this->edge($j - 1, $j))
                        && ($e['strict'] === null || $this->slice($i, $j) === $e['strict'])) {
                        $end = max($end, $j);
                    }
                }
                if ($j >= $n) {
                    break;
                }
                if (!$this->units[$j]['w'] && isset($node->next[' '])) {
                    while ($j < $n && !$this->units[$j]['w']) {
                        $j++;
                    }
                    $node = $node->next[' '];
                } else {
                    $node = $node->next[$this->units[$j++]['c']] ?? null;
                }
            }
            $ends[] = $end;
        }
        return $ends;
    }

    /** @param array<string, mixed> $e */
    private function leftOk(array $e, bool $plain): bool
    {
        if ($this->edge($this->from - 1, $this->from)) {
            return true;
        }
        if ($plain || $e['len'] < 3) {
            return false;
        }
        $s = '';
        for ($k = $this->from - 1; $k >= 0 && $k >= $this->from - 4 && $this->units[$k]['w']; $k--) {
            $s = $this->units[$k]['c'] . $s;
            if ($this->edge($k - 1, $k) && in_array($s, $e['pre'], true)) {
                return true;
            }
        }
        return false;
    }

    /** @param array<string, mixed> $e */
    private function rightOk(array $e, int $to, bool $plain): bool
    {
        if ($this->edge($to - 1, $to)) {
            return true;
        }
        if ($plain || $e['len'] < 3) {
            return false;
        }
        $s = '';
        for ($k = $to; $k < count($this->units) && $k < $to + 4 && $this->units[$k]['w']; $k++) {
            $s .= $this->units[$k]['c'];
            if ($this->edge($k, $k + 1) && in_array($s, $e['suf'], true)) {
                return true;
            }
        }
        return false;
    }

    /**
     * Where the word ends if it is only written again and again, or 0.
     * Runs count as one letter, and a word that ends as it begins may share that letter.
     */
    private function repeated(int $to): int
    {
        $word = [];
        for ($k = $this->from; $k < $to; $k++) {
            if (!$word || $this->units[$k]['c'] !== end($word)) {
                $word[] = $this->units[$k]['c'];
            }
        }
        $last = $i = count($word) - 1;
        if ($last < 2) {
            return 0;
        }
        $period = $word[0] === $word[$last] ? $last : $last + 1;
        for (; !$this->edge($to - 1, $to); $to++) {
            if ($this->units[$to]['c'] !== $this->units[$to - 1]['c'] && $this->units[$to]['c'] !== $word[++$i % $period]) {
                return 0;
            }
        }
        return $i - $last >= $period ? $to : 0; // the last repeat may be cut short
    }

    /** @param array<string, mixed> $e */
    private function worse(array $e, int $to): bool
    {
        if (!$this->best) {
            return false;
        }
        [$b, $o] = $this->best;
        return $to < $b || ($to === $b && ($e['severity'] < $o['severity']
            || ($e['severity'] === $o['severity'] && $e['order'] >= $o['order'])));
    }

    /**
     * @param array<string, mixed> $e
     * @param array<string, int|bool> $st
     */
    private function accept(array $e, int $to, array $st): void
    {
        if ($this->worse($e, $to)) {
            return;
        }
        if ($e['strict'] !== null && $this->slice($this->from, $to) !== $e['strict']) {
            return;
        }
        if ($this->units[$to - 1]['c'] === '!' || ($st['seps'] && !$st['seg'])) {
            return;
        }
        if ($st['native'] < 1 || ($st['digits'] && $st['native'] < 2)) {
            return;
        }
        if ($e['len'] <= 3 && ($st['short'] || $st['letters'] || ($e['ascii'] && ($st['edgeDigit'] || $st['lastDigit'])))) {
            return;
        }
        if ($st['wild'] && ($e['severity'] < 2 || $e['len'] < ($e['ascii'] ? 4 : 3) || $st['native'] < 2 || $st['wild'] > $e['len'] - 2 || $st['lastWild'])) {
            return;
        }
        if ($st['seps']) {
            // Split in two by a space: only long severe words, both parts 2+ letters.
            $split = $st['seps'] === 1 && $e['severity'] === 3 && $e['len'] > 4 && $st['first'] > 1 && $st['seg'] > 1;
            if (($st['multi'] || $st['seg'] > 1) && ($st['blank'] ? !$split : $e['len'] < ($e['ascii'] ? 4 : 3) || $e['severity'] < 2)) {
                return;
            }
            if ($e['len'] < ($e['cjk'] && !$st['blank'] ? 2 : 3)) {
                return;
            }
        }
        $loose = $st['seps'] > 0 && !$e['cjk'];
        if (($e['left'] || $loose || $st['wild']) && !$this->leftOk($e, $loose)) {
            return;
        }
        if (($e['right'] || $loose) && !$this->rightOk($e, $to, $loose)) {
            $to = $st['seps'] || $st['wild'] || $e['len'] < 3 ? 0 : $this->repeated($to);
            if (!$to || $this->worse($e, $to)) {
                return;
            }
        }
        $this->best = [$to, $e];
    }

    /** @param array<string, int|bool> $st */
    private function walk(Node $node, int $i, string $last, array $st, int $depth): void
    {
        if ($last !== ' ') {
            foreach ($node->entries as $e) {
                $this->accept($e, $i, $st);
            }
        }
        $n = count($this->units);
        if ($i >= $n || $depth > 64) {
            return;
        }
        $u = $this->units[$i];
        $c = $u['c'];
        $next = $st;
        $next['seg']++;
        $next['lastDigit'] = $next['lastWild'] = false;
        if (isset($node->next[' '])) {
            $j = $i;
            while ($j < $n && !$this->units[$j]['w'] && $j - $i < 4) {
                $j++;
            }
            if ($j > $i || $st['native']) {
                $this->walk($node->next[' '], $j, ' ', ['seg' => 0] + $st, $depth + 1);
            }
        }
        if ($u['w'] && isset($node->next[$c])) {
            $this->walk($node->next[$c], $i + 1, $c, ['native' => $st['native'] + 1] + $next, $depth + 1);
        }
        $alt = self::$alts[$c] ?? [];
        $usable = !isset(self::INNER[$c]) || ($i !== $this->from && $i + 1 < $n && $this->units[$i + 1]['w']);
        foreach ($usable ? $alt : [] as $a) {
            if (isset($node->next[$a])) {
                $s = $next;
                if (self::isDigit($c)) {
                    $s['digits']++;
                    $s['edgeDigit'] = $s['edgeDigit'] || $i === $this->from;
                    $s['lastDigit'] = true;
                } elseif ($u['w']) {
                    $s['letters'] = true;
                }
                $this->walk($node->next[$a], $i + 1, $a, $s, $depth + 1);
            }
        }
        foreach (self::$homo[$c] ?? [] as $a) {
            if (isset($node->next[$a])) {
                $this->walk($node->next[$a], $i + 1, $a, $next, $depth + 1);
            }
        }
        if ($i === $this->from) {
            return;
        }
        if ($c === $last) {
            $s = $st;
            if ($this->units[$i - 1]['c'] === $c) {
                $s['short'] = $s['short'] || $u['run'] - $i + 1 < 3;
            } else {
                $s['hops']++;
            }
            if ($s['hops'] <= self::MAX_HOPS) {
                $this->walk($node, $u['run'], $last, $s, $depth + 1);
            }
        } elseif ($st['hops'] < self::MAX_HOPS && in_array($last, $alt, true)) {
            $this->walk($node, $i + 1, $last, ['short' => true, 'hops' => $st['hops'] + 1] + $st, $depth + 1);
        }
        if ($u['w'] || $last === ' ') {
            return;
        }
        $weak = isset(self::WEAK_WILD[$c]) && $i + 1 < $n && ($this->units[$i + 1]['w'] || $this->units[$i + 1]['c'] === $c);
        $twin = $this->units[$i - 1]['c'] === $c;
        if ($st['native'] && $st['wild'] < self::MAX_WILD && (isset(self::WILD[$c]) || mb_ord($c, 'UTF-8') >= 0x1f000
            || ($weak && ($twin ? $st['lastWild'] : $st['wild'] === 0)))) {
            $vowels = $weak && !$twin && $u['run'] === $i + 1;
            foreach ($node->next as $ch => $child) {
                $ch = (string) $ch;
                if ($ch !== ' ' && (!$vowels || str_contains('aeiou', $ch))) {
                    $this->walk($child, $i + 1, $ch, ['wild' => $st['wild'] + 1, 'lastWild' => true] + $next, $depth + 1);
                }
            }
        }
        $j = $i;
        $blank = $st['blank'];
        while ($j < $n && !$this->units[$j]['w'] && !self::starter($this->units[$j]['c']) && $j - $i < 4) {
            $blank = self::isBlank($this->units[$j++]['c']) || $blank;
        }
        if ($j > $i && $j < $n) {
            $this->walk($node, $j, $last, ['seps' => $st['seps'] + 1, 'blank' => $blank,
                'multi' => $st['multi'] || $st['seg'] > 1, 'first' => $st['first'] ?: $st['seg'], 'seg' => 0] + $st, $depth + 1);
        }
    }
}
