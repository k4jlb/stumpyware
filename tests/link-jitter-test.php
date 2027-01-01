<?php
// StumpyWare 1.9.9 - test of the jitter slack behind the link dots (lq_grade / lq_hold / lq_fact in the installer).
//   php tests/link-jitter-test.php [installer]      changes nothing, needs no node
$f = $argv[1] ?? __DIR__ . '/../install-connect-lookup.sh';
$t = file_get_contents($f); $a = strpos($t, 'const LQ_EVERY'); $b = strpos($t, '// ---------- 1.7.27-rc3', $a); eval(substr($t, $a, $b - $a));
$new = function_exists('lq_jit_on');
$bad = 0; function ck(string $n, bool $ok, $got): void { global $bad; echo $ok ? '  PASS  ' : '  FAIL  ', $n, ' (', json_encode($got), ")\n"; if (!$ok) $bad++; }
function mk(int $j): array { return ['rtt' => 40, 'jl' => $j, 'jr' => 5, 'll' => 0, 'lr' => 0, 'kl' => 20, 'kr' => 20, 'xl' => 0, 'xr' => 0, 'dl' => 20, 'dr' => 20, 'al' => 5, 'ar' => 5, 'ml' => 0.0, 'mr' => 0.0]; }
// feed one reading per round, the same way lq_update does; returns the colors shown
function run(array $js): string {
    global $new; $s = null; $out = '';
    foreach ($js as $j) {
        [$raw, $why] = ($new ? lq_grade(mk($j), false, 0, '', null, lq_jit_on($s)) : lq_grade(mk($j), false, 0, '', null));
        $s = lq_hold($s, $raw, $why, lq_fact($raw, $why)); $out .= $s['shown'];
    }
    return $out;
}
$r = run([50, 50, 50, 50]); ck('steady 50 ms: green', $r === 'gggg', $r);
$r = run([50, 50, 140, 140]); ck('140 ms (clearly over): orange at once', $r === 'ggoo', $r);
$r = run([50, 50, 103, 50, 103, 50, 50, 50]); ck('one 103 between good readings: never orange', strpos($r, 'o') === false, $r);
$r = run([50, 50, 103, 110, 105, 116, 103, 110]); ck('103-116 in a row: orange after 3 readings and stays', preg_match('/^gg[go]?[go]?o+$/', $r) && substr($r, -3) === 'ooo', $r);
$r = run([50, 140, 140, 140, 103, 96, 110, 92, 105, 88, 99, 101]); ck('once orange, 88-110 hovering: stays orange (no flipping)', substr($r, 3) === str_repeat('o', 9), $r);
$r = run([50, 140, 140, 140, 70, 70, 70, 70]); ck('falls to 70: goes back to green after 3 readings', substr($r, -1) === 'g' && substr($r, 3, 2) === 'oo', $r);
$r = run([50, 140, 140, 140, 96, 96, 96, 96, 96]); ck('stuck at 96: still orange (under 100 but over 85)', substr($r, -1) === 'o', $r);
$flips = function (string $r) { return strlen(preg_replace('/(.)\1+/', '$1', $r)) - 1; };
$hover = []; $v = [103, 99, 108, 97, 116, 98, 104, 96, 110, 99, 105, 95, 107, 99, 103, 101]; $r = run(array_merge([50, 50], $v)); ck('hovering around the 100 line: at most 1 color change', $flips($r) <= 1, $r);
// the saved state keeps the jitter reason for as long as the dot is shown orange (lq_jit_on reads it); also when loss and jitter are both over
$s = null; $ok = true; foreach ([50, 140, 140, 96, 90, 88, 99, 86] as $j) { [$raw, $why] = lq_grade(mk($j), false, 0, '', null, lq_jit_on($s)); $s = lq_hold($s, $raw, $why, lq_fact($raw, $why)); if ($j > 50 && ($s['shown'] !== 'o' || !lq_jit_on($s))) $ok = false; }
ck('orange from jitter: saved reason still says jitter at every step (96, 90, 88, 99, 86)', $ok, $s['shown']);
$m = mk(140); $m['ml'] = 1.5; $m['hl'] = 0; [$raw, $why] = lq_grade($m, false, 0, '', null, false); $s = lq_hold(null, $raw, $why, lq_fact($raw, $why)); $m2 = mk(90); $m2['ml'] = 1.5;
[$raw2, $why2] = lq_grade($m2, false, 0, '', null, lq_jit_on($s)); $s = lq_hold($s, $raw2, $why2, lq_fact($raw2, $why2)); ck('loss and jitter together, jitter falls to 90: still orange, jitter still remembered', $s['shown'] === 'o' && lq_jit_on($s), $s['sw']);
echo $bad ? "RESULT: $bad failed\n" : "RESULT: all passed\n"; exit($bad ? 1 : 0);
