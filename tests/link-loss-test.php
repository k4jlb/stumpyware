<?php
// StumpyWare - test of the lost-packet count behind the link dots (lq_count in the installer).
//   php tests/link-loss-test.php [installer]      changes nothing, needs no node
$f = $argv[1] ?? __DIR__ . '/../install-connect-lookup.sh';
$t = file_get_contents($f); $a = strpos($t, 'const LQ_EVERY'); $b = strpos($t, '// ---------- 1.7.27-rc3', $a); eval(substr($t, $a, $b - $a));
$bad = 0; function ck(string $n, bool $ok, $got): void { global $bad; echo $ok ? '  PASS  ' : '  FAIL  ', $n, ' (', json_encode($got), ")\n"; if (!$ok) $bad++; }
// one talker for $sec seconds, read every 3 s, losing $pct percent; $x = the lost number, $now = the clock; $uk = seconds since the last un-key
function talk(&$c, float &$now, float &$x, float &$pk, int $sec, float $pct, int $uk = -1): ?float {
    $l = null; for ($i = 0; $i < $sec; $i += 3) { $now += 3; $x += 1.5 * $pct; $pk += 150; $l = read1($c, $now, $x, $pk, 1, $uk); } return $l;
}
function read1(&$c, float $now, float $x, float $pk, int $k, int $uk = -1): ?float {
    return lq_count($c, ['ch' => 'IAX2/10.0.0.1:4569-1', 'jl' => 8, 'xl' => (int)round($x), 'kl' => intdiv((int)$pk, 1000), 'xr' => 0, 'kr' => 0], ['k' => $k, 'uk' => $uk], $now, true)[0];
}
function fresh(): array { return [null, 1000.0, 0.0, 0.0]; }
[$c, $n, $x, $p] = fresh(); $r = talk($c, $n, $x, $p, 36, 2); ck('under 40 seconds of talk: not judged', $r === null, $r);
$r = talk($c, $n, $x, $p, 60, 2); ck('2 % lost reads 2 %', $r !== null && abs($r - 2) <= 0.2, $r);
$x0 = $x; $x = 0.0; $n += 3; $p += 150; $r = read1($c, $n, $x, $p, 1); ck('the lost number starts again: the old history is gone, not judged', $r === null, $r);
$r = talk($c, $n, $x, $p, 60, 2); ck('after that 2 % reads 2 % again, not less', $r !== null && abs($r - 2) <= 0.2, $r);
$p = 0.0; $n += 3; $r = read1($c, $n, $x, $p, 1); ck('the packet number starts again (a new call, same name): not judged', $r === null, $r);
[$c, $n, $x, $p] = fresh(); $x = 500.0; talk($c, $n, $x, $p, 90, 2); $x -= 4; $n += 3; $p += 150; $r = read1($c, $n, $x, $p, 1);
ck('4 late packets taken off again: normal, the count goes on', $r !== null && abs($r - 1.7) <= 0.3, $r);
[$c, $n, $x, $p] = fresh(); for ($i = 0; $i < 12; $i++) { $r = talk($c, $n, $x, $p, 12, 0, $i ? 20 : -1); $x += 10; $n += 3; read1($c, $n, $x, $p, 0, 1); }
ck('10 false losses at every un-key are not counted', $r === 0.0, $r);
[$c, $n, $x, $p] = fresh(); talk($c, $n, $x, $p, 90, 3); $n += 599; $r = read1($c, $n, $x, $p, 0, 599); $n += 5; $r2 = read1($c, $n, $x, $p, 0, 604); ck('older than 10 minutes: gone', $r2 === null, $r2);
// the other end's report (their packet number in thousands, their lost number)
$c = null; $r = null; $g = function (int $kr, int $xr, float $now, bool $marks = true) use (&$c) { return lq_count($c, ['ch' => 'x', 'jl' => 8, 'xl' => 0, 'kl' => 0, 'xr' => $xr, 'kr' => $kr], ['k' => 0], $now, $marks)[1]; };
for ($i = 0; $i <= 12; $i++) $r = $g(50 + $i, 500 + 20 * $i, 1000.0 + 21 * $i); ck('their report, 2 % lost, reads 2 %', $r !== null && abs($r - 2) <= 0.2, $r);
$r = $g(62, 0, 1273.0); ck('their lost number starts again: not judged', $r === null, $r);
$c = null; for ($i = 0; $i <= 12; $i++) $r = $g(50 + $i, 500 + 20 * $i, 1000.0 + 21 * $i, false); ck('this node does not mark the end of a transmission: their report is not used', $r === null, $r);
echo $bad ? "RESULT: $bad failed\n" : "RESULT: all passed\n"; exit($bad ? 1 : 0);
