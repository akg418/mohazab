<?php

declare(strict_types=1);

namespace Mohazab;

/** How offensive a text reads: a small linear model over hashed character n-grams. See spec/SCORE.md. */
final class Score
{
    private const MAX_WORDS = 300;
    private const MAX_LETTERS = 40;
    private static string $model = '';

    /** How likely a reader is to find the text offensive, 0 to 1. Arabic and English only. */
    public static function of(string $text): float
    {
        self::$model = self::$model ?: (string) file_get_contents(__DIR__ . '/../score.bin');
        $words = self::words(mb_scrub($text, 'UTF-8'));
        if (!$words) {
            return 0.0;
        }
        $seen = [];
        foreach ($words as $k => $w) {
            $y = [60, ...$w, 62];
            for ($n = 2; $n <= 5; $n++) {
                for ($i = 0; $i + $n <= count($y); $i++) {
                    $seen[self::hash(array_slice($y, $i, $n))] = true;
                }
            }
            $seen[self::hash([61, ...$w])] = true;
            if ($k > 0) {
                $seen[self::hash([...$words[$k - 1], 32, ...$w])] = true;
            }
        }
        $sum = 0;
        foreach ($seen as $h => $_) {
            $byte = ord(self::$model[16 + $h]);
            $sum += $byte < 128 ? $byte : $byte - 256;
        }
        [, $scale, $bias] = unpack('e2', self::$model);
        return floor(1e4 / (1 + exp(-($bias + $scale * $sum / sqrt(count($seen))))) + 0.5) / 1e4;
    }

    /** @return list<list<int>> code points of each word */
    private static function words(string $text): array
    {
        $out = $word = [];
        $text = (string) preg_replace('~https?://[^ \t\r\n]+|@[^ \t\r\n]+|&[a-zA-Z0-9]+;~', ' ', $text);
        foreach ([...Mohazab::scan($text), ['w' => false]] as $u) {
            $n = count($word);
            if (!$u['w']) {
                if ($n) {
                    $out[] = $word;
                }
                if (count($out) === self::MAX_WORDS) {
                    break;
                }
                $word = [];
                continue;
            }
            $c = mb_ord($u['c'], 'UTF-8');
            if ($n < self::MAX_LETTERS && !($n > 1 && $word[$n - 1] === $c && $word[$n - 2] === $c)) {
                $word[] = $c;
            }
        }
        return $out;
    }

    /** @param list<int> $codes */
    private static function hash(array $codes): int
    {
        $h = 2166136261;
        foreach ($codes as $c) {
            $h = (($h ^ $c) * 16777619) & 0xffffffff;
        }
        return $h >> 16;
    }
}
