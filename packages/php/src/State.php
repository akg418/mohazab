<?php

declare(strict_types=1);

namespace Mohazab;

/** @internal A prefilter state: trie nodes, each with the letters that may have led to it. */
final class State
{
    /** @var array<int|string, State> */
    public array $next = [];

    /** @param list<array{Node, array<int|string, true>}> $nodes */
    public function __construct(public readonly array $nodes)
    {
    }
}
