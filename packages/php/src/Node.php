<?php

declare(strict_types=1);

namespace Mohazab;

/** @internal */
final class Node
{
    /** @var array<int|string, Node> */
    public array $next = [];
    /** @var list<array<string, mixed>> */
    public array $entries = [];
}
