<?php

declare(strict_types=1);

foreach (['Node', 'State', 'MatchResult', 'Mohazab', 'Score'] as $class) {
    require __DIR__ . "/../src/$class.php";
}

use Mohazab\Mohazab;

$failed = 0;
$same = static function (mixed $got, mixed $want, string $what) use (&$failed): void {
    if ($got !== $want) {
        $failed++;
        echo "FAIL $what\n  got  ", json_encode($got, JSON_UNESCAPED_UNICODE), "\n  want ", json_encode($want, JSON_UNESCAPED_UNICODE), "\n";
    }
};

$f = new Mohazab();
$cases = json_decode((string) file_get_contents(__DIR__ . '/../../../spec/conformance.json'), true, 512, JSON_THROW_ON_ERROR);
foreach ($cases as [$text, $want]) {
    $same(array_map(static fn ($m) => [$m->word, $m->match, $m->language, $m->severity, $m->category, $m->directed], $f->find($text)), $want, $text);
}
$spec = static fn (string $name): array => json_decode((string) file_get_contents(__DIR__ . "/../../../spec/$name.json"), true, 512, JSON_THROW_ON_ERROR);
foreach ($spec('options') as [$options, $text, $want, $masked]) {
    $g = new Mohazab(...$options);
    $same([array_map(static fn ($m) => [$m->word, $m->match, $m->language, $m->severity, $m->category, $m->directed], $g->find($text)),
        $g->censor($text)], [$want, $masked], json_encode($options) . " $text");
}
foreach (['b ', 'و ', '草', 'a'] as $s) {
    $time = static function (int $n) use ($f, $s): float {
        $best = INF;
        for ($i = 0; $i < 3; $i++) {
            $start = microtime(true);
            $f->find(str_repeat($s, $n));
            $best = min($best, microtime(true) - $start);
        }
        return $best;
    };
    $time(1000);
    // 8 when linear, 64 when quadratic; a busy machine gets more tries
    for ($i = 0; $i < 5 && ($ratio = $time(8000) / $time(1000)) >= 24; $i++);
    $same($ratio < 24, true, "linear time: $s");
}
foreach ($spec('scores') as [$text, $want]) {
    $same(abs(\Mohazab\Score::of($text) - $want) < 1e-3, true, "score $text");
}
$same((new Mohazab(languages: ['ar']))->check('fuck'), false, 'languages');
$same((new Mohazab(languages: ['tr']))->check('bok'), true, 'explicit-only word');
$same($f->check('bok'), false, 'explicit-only word off by default');
$same((new Mohazab(minSeverity: 3))->check('damn'), false, 'minSeverity');
$same((new Mohazab(words: ['foobar']))->check('f00bar'), true, 'words');
$same((new Mohazab(allow: ['damn']))->check('damn'), false, 'allow');
$same($f->censor('what the fuck'), 'what the ****', 'censor');
$same($f->censor('what the fuck', fn ($m) => $m->language), 'what the en', 'censor callback');
try {
    new Mohazab(languages: ['xx']);
    $same(true, false, 'unknown language');
} catch (InvalidArgumentException) {
}
echo count($cases), " conformance cases, $failed failures\n";
exit($failed ? 1 : 0);
