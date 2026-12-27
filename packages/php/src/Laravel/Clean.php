<?php

declare(strict_types=1);

namespace Mohazab\Laravel;

use Closure;
use Illuminate\Contracts\Validation\ValidationRule;
use Mohazab\Mohazab;

/** Laravel rule: 'comment' => ['required', new Clean()] */
final class Clean implements ValidationRule
{
    private static ?Mohazab $shared = null;

    public function __construct(private readonly ?Mohazab $filter = null)
    {
    }

    public function validate(string $attribute, mixed $value, Closure $fail): void
    {
        $filter = $this->filter ?? self::$shared ??= new Mohazab();
        if (is_string($value) && $filter->check($value)) {
            $fail('The :attribute contains inappropriate language.');
        }
    }
}
