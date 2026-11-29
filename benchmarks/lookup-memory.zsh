#!/usr/bin/env zsh
# Run each case in a fresh process under a peak RSS measurement tool.
emulate -LR zsh
if (( $# != 3 )) || [[ $1 != <-> || $2 != (id-first|id-last) || $3 != (build|lookup) ]]; then
  print -u2 -r -- 'usage: lookup-memory.zsh bytes id-first|id-last build|lookup'
  exit 2
fi
path=()
source "${ZJSON_BENCH_ROOT:-${0:A:h:h}}/zjson.zsh" || exit 1
payload=${(l:$1::A:):-}
if [[ $2 == id-first ]]; then
  wire='{"id":"ok","data":"'$payload'"}'
else
  wire='{"data":"'$payload'","id":"ok"}'
fi
if [[ $3 == lookup ]]; then
  zjson_get "$wire" /id && [[ $REPLY == ok && $ZJSON_TYPE == string ]] || exit 1
fi
