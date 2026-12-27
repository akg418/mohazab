<?php

declare(strict_types=1);

namespace Mohazab;

/** One piece of profanity. Offsets are bytes, as used by substr(). */
final class MatchResult
{
    public function __construct(
        public readonly string $word,
        public readonly string $match,
        public readonly string $language,
        public readonly int $severity,
        public readonly int $start,
        public readonly int $end,
        /** hate, religion, threat, sexual, vulgar, insult, or custom for a word you added. */
        public readonly string $category = 'custom',
        /** A second-person word (you, يا, tú) is next to it. False for languages without such a list. */
        public readonly bool $directed = false,
    ) {
    }
}
