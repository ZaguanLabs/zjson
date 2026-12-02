# Benchmarks

Run from the project root:

```sh
zsh -f benchmarks/run.zsh 5
LC_ALL=C zsh -f benchmarks/run.zsh 5
```

The optional argument is the number of samples per workload (1–999, default 5).
Output is TSV with minimum, median, and maximum wall-clock milliseconds per
operation. Comment lines identify Zsh, platform, locale, and an optional run label.
Redirect stdout to retain a result file.

The runner uses only Zsh builtins, parameter expansion, and the native `SECONDS`
timer. It empties `PATH` before sourcing the library. Fixture generation and one
warm-up call occur outside measurement. Samples are sorted as integer
microseconds before calculating the median. The Unicode fixtures use fixed
repetitions so both C and UTF-8 locales receive identical bytes.

Workloads cover increasing numbers of short strings and numbers, long ASCII and
UTF-8 strings, Unicode escapes, simple escapes, nested containers, object
decoding, raw capture, compact capture, and Pointer lookup. Escape-heavy fixtures
also check their decoded values before timing.
The 2026-09-17 run also measures object iteration, two-Pointer multi-get, and
encoding an already decoded object.

These are warm, in-process measurements. They measure neither startup time nor
peak memory use. CPU load, Zsh version, and hardware affect the results; compare
runs on the same machine. There are no timing thresholds in the correctness
suite.

To compare another trusted checkout with the same runner:

```sh
ZJSON_BENCH_ROOT=/path/to/other/zjson ZJSON_BENCH_LABEL=other-checkout \
  zsh -f benchmarks/run.zsh 5
```

`ZJSON_BENCH_ROOT` is sourced as library code. `ZJSON_BENCH_LABEL` labels the
output. Lookup is omitted when the selected library does not provide `zjson_get`.

## Nested catalog projection

`benchmarks/run.zsh` also compares both ways of reading a 16-model response
(3,575 bytes). Each path reads the ID and cursor, collects three scalar fields
per row, walks the input modalities and service tiers, and keeps the selected
model's reasoning-effort array as source text. The runner compares every
returned type and value before timing. Each timed sample starts with the JSON
text and includes all parsing and lookups.

| Path | Minimum | Median | Maximum |
| --- | ---: | ---: | ---: |
| Repeated object and array parsing | 109.604 ms | 110.034 ms | 111.694 ms |
| Parsed document and indexed reads | 31.180 ms | 31.381 ms | 31.801 ms |

Seven warm samples per path on Linux x86-64, Zsh 5.9.2, C.UTF-8. The indexed
path was 3.5× faster on this fixture. These timings cover the in-process
projection only.

## Large model catalog projection

`benchmarks/large-catalog.zsh` reproduces Podex's synthetic 40-model catalog
and accepts an optional path to a Codex catalog. It runs one operation per
process. `point` looks up the first context window with a JSON Pointer.
`index` builds an index and reads that same value. `project` builds an index
and reads each model's slug, context window, effective window percentage, and
auto-compaction limit in row order. An empty type marks an absent field.

| Fixture | Operation | 0.3.0 median | 0.3.1 median | 0.3.0 peak RSS | 0.3.1 peak RSS |
| --- | --- | ---: | ---: | ---: | ---: |
| Synthetic, 681,883 bytes | Index and first read | 143.42 ms | 25.12 ms | 69.8 MiB | 13.0 MiB |
| Synthetic | Four-field projection | 247.00 ms | 30.46 ms | 69.7 MiB | 13.0 MiB |
| Codex reference, 667,892 bytes | Index and first read | 211.80 ms | 142.46 ms | 67.7 MiB | 12.1 MiB |
| Codex reference | Four-field projection | 255.61 ms | 149.47 ms | 67.7 MiB | 12.1 MiB |
| Local Codex cache, 604,514 bytes | Four-field projection | 205.62 ms | 118.27 ms | 61.6 MiB | 11.6 MiB |

Medians are from seven fresh processes per case on Linux x86-64 using psh
1.0.0-rc6 build `59e6486ba99c` and `LC_ALL=C.UTF-8`. Timing begins after
the fixture is loaded or constructed. GNU time measures peak RSS for the
whole process. Loading the reference file strips its final LF, as in Podex.
The 0.3.0 single-Pointer lookup used 14.7 MiB on the synthetic catalog and
13.9 MiB on the reference. Both full projections remain above the requested
25 ms target.

```sh
LC_ALL=C.UTF-8 /usr/bin/time -f '%M KiB' psh -f benchmarks/large-catalog.zsh project
LC_ALL=C.UTF-8 /usr/bin/time -f '%M KiB' psh -f benchmarks/large-catalog.zsh project /path/to/models.json
```

Set `ZJSON_BENCH_ROOT` to a trusted 0.3.0 checkout to repeat the baseline.

### Retest against 0.3.1

The large-document walker now consumes a separator together with the following
token and handles short ASCII strings directly. It also reuses validation for
identical long string fragments and uses smaller source pages.

| Fixture | 0.3.1 projection | 0.3.2 projection | 0.3.1 peak RSS | 0.3.2 peak RSS |
| --- | ---: | ---: | ---: | ---: |
| Synthetic catalog | 31.19 ms | 28.52 ms | 12.9 MiB | 11.8 MiB |
| Codex reference | 160.24 ms | 106.92 ms | 12.0 MiB | 11.4 MiB |
| Local Codex cache | 124.82 ms | 84.58 ms | 11.5 MiB | 10.7 MiB |

These are medians across 15 fresh processes per case on psh rc6 build
`160f20872ebf` in `C.UTF-8`, alternating between 0.3.1 and 0.3.2 after
warmup. The `project` command above measures the parser and
typed reads after loading the catalog.

An offline Podex terminal fixture separately measured launch to the composer
with the Codex reference catalog and a 46,168-byte configuration. Across
60 alternating warm launches per library, native startup p95 fell from
242.64 ms to 186.69 ms. The two updated batches of 30 reached 190.67 ms and
184.62 ms p95. The fixture forced native cache loading in a disposable Podex
copy. Its settings output matched the Python reader with an empty command
path for the native read.

## String-scanner comparison, 2026-09-12

Five samples after one warm-up, Zsh 5.9.2, Linux x86-64, C.UTF-8, on the same
local machine. The baseline was a temporary copy of the current library with
the original separate quote and backslash searches restored. Diagnostics and
Pointer code were identical, isolating the scanner change. Both runs used the
same benchmark runner and fixtures.

| Validation workload | Bytes | Original median | Updated median | Speedup |
| --- | ---: | ---: | ---: | ---: |
| 1,000 short strings | 4,001 | 97.263 ms | 69.198 ms | 1.41× |
| 2,000 short strings | 8,001 | 268.930 ms | 151.511 ms | 1.78× |
| 4,000 short strings | 16,001 | 812.762 ms | 356.766 ms | 2.28× |
| 4,000 numbers | 8,001 | 239.803 ms | 238.109 ms | 1.01× |
| One 100 KB ASCII string | 100,002 | 17.306 ms | 16.957 ms | 1.02× |

The scanner now locates the first quote or backslash together. For unescaped
strings, this stops at the closing quote. Previously, each string triggered a
search for a backslash through the remaining document, producing repeated scans
of the same suffix. Token-dense documents still have substantial traversal cost;
this optimization addresses that specific repeated search.

Complete distributions and the remaining workloads are in
[before.tsv](results/2026-09-12-before.tsv) and
[after.tsv](results/2026-09-12-after.tsv).

## Unicode and embedding review, 2026-09-12

The integration review identified strict UTF-8 validation and Unicode escape
decoding as expensive paths. Successful validation now avoids constructing a
repaired copy. An active UTF-8 locale uses Zsh's native multibyte validity
classes plus a Unicode upper-bound check; C and other locales use byte-pattern
validation. Malformed input still reaches the established scanner for exact
error offsets and repair semantics. Strict validation remains mandatory.

Escaped Unicode uses a constant byte lookup table for locale-independent
encoding and a per-string code-point cache. After 256 distinct entries, the
cache is disabled to avoid repeated failed lookups on varied text. The
comparison includes a varied-escape workload to exercise this case.

Seven rounds of separate processes, alternating implementation order, pinned
to CPU 2, Zsh 5.9.2, Linux x86-64, C.UTF-8. Each workload has one warm-up and then
two or five timed iterations per process. Values below are medians of the seven
process averages, in milliseconds. The original parser is zcoder `ec78880`;
the zjson release is `3067829` (0.1.0). Reference source was copied into temporary
directories without compiled wordcode, and each process used the same runner.

| Workload | Original zcoder | zjson 0.1.0 | Updated zjson | Speedup vs 0.1.0 |
| --- | ---: | ---: | ---: | ---: |
| ASCII string, 100 KB | 16.228 | 16.488 | 16.605 | 0.99× |
| 4,000 short strings | 770.115 | 354.414 | 358.838 | 0.99× |
| 25,000 Unicode code points, 75 KB | 7.755 | 44.748 | 15.364 | 2.91× |
| Quote the same Unicode text | 41.950 | 38.476 | 9.652 | 3.99× |
| 2,000 repeated `\u00e9` escapes | 60.986 | 85.790 | 45.910 | 1.87× |
| 2,000 distinct Unicode escapes | 60.893 | 87.397 | 76.056 | 1.15× |

ASCII and dense-string medians changed by about 1% in this run. Raw Unicode
parsing remains slower than the original parser, which does not perform strict
input UTF-8 validation and uses a character array instead of zjson's byte array.
The results establish improvements against zjson's previous correctness
contract; they do not equate the validation work of the two parsers.

All 126 measurements are in [unicode.tsv](results/2026-09-12-unicode.tsv).
The standalone comparison runner uses only Zsh:

```sh
zsh -f benchmarks/compare.zsh /path/to/zjson/zjson.zsh zjson
zsh -f benchmarks/compare.zsh /path/to/original/lib/json.zsh json
```

The trusted entry file must provide `PREFIX_begin`, `PREFIX_discard_value`,
`PREFIX_quote`, and `PREFIX_TOKEN_TYPE` (uppercase variable prefix). The accepted
function prefixes are `json` and `zjson`. No application checkout is needed for
normal tests or benchmarks; an original parser is supplied only for an explicit
comparison. CPU pinning in the recorded experiment was provided by the external
measurement driver, outside the pure Zsh runner.

## Correctness and API additions, 2026-09-17

Nine samples, Zsh 5.9.2, Linux x86_64, C.UTF-8, on the same local machine. The
full distribution is in
[correctness-and-apis.tsv](results/2026-09-17-correctness-and-apis.tsv).

| Workload | Median |
| --- | ---: |
| 4,000 numbers, validation | 230.706 ms |
| 4,000 short strings, validation | 348.417 ms |
| Envelope, object decode | 52.586 ms |
| Envelope, object callback iteration | 52.375 ms |
| Envelope, two-Pointer multi-get | 59.231 ms |
| Envelope, encode decoded object | 52.987 ms |

The recorded 2026-09-12 five-sample medians for 4,000 numbers and strings were
238.109 ms and 356.766 ms. These runs are not a controlled alternating A/B
experiment, but the direction is consistent with removing redundant private
`emulate` scopes on scanner helpers. Compact capture remains close to its
previous cost on the small envelope while now joining an array of parts, which
avoids repeated full-output concatenation on large containers.

The full byte-array representation was retained, so no peak-memory column was
added. Successful whole-document operations now clear `ZJSON_CHARS` at EOF, but
Zsh has no portable per-operation peak-RSS primitive. Token APIs intentionally
retain the array until the next `zjson_begin`.

## Post-review performance fixes, 2026-09-17

The zcoder integration review measured two regressions in the initial 0.2.0
work: extra UTF-8 prefix scans and unconditional byte-array copying for every
object callback. The fixes use one candidate-leader scan before the exact
forbidden-prefix checks, and rebuild the outer byte array only after a callback
calls `zjson_begin`.

The same review workload, Zsh 5.9.2, Linux x86_64, seven samples, C.UTF-8:

| Workload | 0.1.0 median | Initial 0.2.0 review | 0.2.1 |
| --- | ---: | ---: | ---: |
| Ollama stream chunk | 0.526–0.532 | 0.480–0.490 | 0.489 |
| Ollama tool response | 1.507–1.551 | 1.399–1.443 | 1.435 |
| Quote 16,384 `é` characters | 3.805–3.828 | 4.434–4.997 | 3.747 |
| Validate the same string | 6.569–6.620 | 7.182–7.231 | 6.487 |
| Three separate Pointers | not recorded | 4.146–4.324 | 4.223 |
| One multi-Pointer lookup | unavailable | 1.757–1.812 | 1.815 |
| Object callbacks, 500 fields | unavailable | 333.548–335.413 | 87.184 |
| Object decode, 500 fields | 65.791–67.753 | 65.893–66.270 | 63.603 |

The fixed C-locale medians were 9.315 ms for Unicode quoting and 11.852 ms for
validation, improved from the review's 9.646 ms and 12.527 ms. Callbacks remain
somewhat slower than direct object decoding because each member still enters an
explicit context scope; the remaining difference is function and scalar-state
overhead rather than an array copy. Direct decoding remains the best hot-path
choice when all members are needed.

The complete distributions are in
[performance-review.tsv](results/2026-09-17-performance-review.tsv). These are
local microbenchmarks from the zcoder integration workload, not threshold tests.

## Peak memory for a single Pointer lookup

The Podex fixture looks up `/id` in an object with a two-byte ID and an ASCII
string sibling. Both modes load the library and construct the same document.
Lookup also verifies that the result is the string `ok`.

Each cell below is the median peak RSS in KiB across three fresh processes on
Linux x86-64 under `LC_ALL=C.UTF-8`. GNU time measured the whole process.
The baseline is zjson 0.2.1 at `acf233b`. The final column subtracts the
updated build-only median from the updated lookup median. Small differences
around zero reflect process-to-process variation.

| Shell | Sibling | ID position | Baseline build | Baseline lookup | Updated build | Updated lookup | Added KiB |
| --- | ---: | --- | ---: | ---: | ---: | ---: | ---: |
| Zsh 5.9.2 | 0 B | first | 3,612 | 3,572 | 3,820 | 3,664 | -156 |
| Zsh 5.9.2 | 0 B | last | 3,804 | 3,740 | 3,764 | 3,828 | 64 |
| Zsh 5.9.2 | 256 KiB | first | 4,496 | 29,100 | 4,284 | 8,280 | 3,996 |
| Zsh 5.9.2 | 256 KiB | last | 4,040 | 29,020 | 4,380 | 8,304 | 3,924 |
| Zsh 5.9.2 | 1 MiB | first | 6,724 | 106,076 | 6,636 | 13,616 | 6,980 |
| Zsh 5.9.2 | 1 MiB | last | 6,700 | 105,856 | 6,428 | 13,720 | 7,292 |
| psh 1.0.0-rc4 | 0 B | first | 3,896 | 3,896 | 3,920 | 3,856 | -64 |
| psh 1.0.0-rc4 | 0 B | last | 4,080 | 3,856 | 3,856 | 3,980 | 124 |
| psh 1.0.0-rc4 | 256 KiB | first | 4,688 | 29,128 | 4,844 | 8,560 | 3,716 |
| psh 1.0.0-rc4 | 256 KiB | last | 4,644 | 28,936 | 4,772 | 8,484 | 3,712 |
| psh 1.0.0-rc4 | 1 MiB | first | 6,764 | 105,080 | 6,928 | 13,516 | 6,588 |
| psh 1.0.0-rc4 | 1 MiB | last | 6,936 | 104,920 | 6,568 | 13,540 | 6,972 |

For the 1 MiB sibling, both shells stayed below the target of 16,384 KiB
above build-only in either field order. The lookup holds the source and uses a
32 KiB byte window backed by a scalar cache. Ordinary runs in skipped strings
can pass through the cache without expanding into a shell array.

To reproduce one set of measurements, run the following loop from the project
root. Set `ZJSON_BENCH_ROOT` to a baseline checkout to measure a different
library with the same fixture. Repeat the loop for additional samples.

```sh
for bytes in 0 262144 1048576; do
  for order in id-first id-last; do
    for mode in build lookup; do
      LC_ALL=C.UTF-8 /usr/bin/time -f "$bytes $order $mode %M KiB" \
        zsh -f benchmarks/lookup-memory.zsh "$bytes" "$order" "$mode"
    done
  done
done
```
