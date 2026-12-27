<?php

declare(strict_types=1);

namespace Mohazab\Laravel;

use Closure;
use Illuminate\Contracts\Validation\ValidationRule;
use Mohazab\Mohazab;

/** Laravel rule: 'comment' => ['required', new Clean()] */
final class Clean implements ValidationRule
{
    /** Matching costs CPU time, so longer text (in bytes) is rejected. */
    public const MAX_BYTES = 40000;

    private static ?Mohazab $shared = null;

    public function __construct(private readonly ?Mohazab $filter = null)
    {
    }

    public function validate(string $attribute, mixed $value, Closure $fail): void
    {
        if (is_string($value) && strlen($value) > self::MAX_BYTES) {
            $fail('The :attribute is too long.');
            return;
        }
        $filter = $this->filter ?? self::$shared ??= new Mohazab();
        if (is_string($value) && $filter->check($value)) {
            $fail('The :attribute contains inappropriate language.');
        }
    }
}
