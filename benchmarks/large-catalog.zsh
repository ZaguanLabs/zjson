#!/usr/bin/env zsh
# Run in a fresh process. The optional JSON file replaces the synthetic catalog.
emulate -LR zsh
if (( $# < 1 || $# > 2 )) || [[ $1 != (build|point|index|project) ]]; then
  print -ru2 -- 'usage: large-catalog.zsh build|point|index|project [catalog.json]'
  exit 2
fi
path=()
source "${ZJSON_BENCH_ROOT:-${0:A:h:h}}/zjson.zsh" || exit 1
zmodload zsh/datetime || exit 1

typeset catalog
typeset -i i
if (( $# == 2 )); then
  catalog=$(<"$2") || exit 1
else
  typeset -a models
  typeset paragraph='A model may use Markdown and output quoted strings. Keep the requested format.'
  typeset instructions=${(l:16000::${paragraph}$'\n':):-}
  zjson_quote "$instructions" || exit 1
  for (( i=1; i<=40; ++i )); do
    models+=("{\"slug\":\"model-$i\",\"context_window\":200000,\"effective_context_window_percent\":95,\"base_instructions\":$REPLY}")
  done
  catalog="{\"models\":[${(j:,:)models}]}"
fi

setopt nomultibyte
typeset -i rows=0
typeset -a projected=()
typeset -F started=$EPOCHREALTIME
case $1 in
  build) ;;
  point)
    zjson_get "$catalog" /models/0/context_window &&
      [[ $ZJSON_TYPE == number ]] || exit 1
    ;;
  index)
    zjson_parse_document "$catalog" &&
      zjson_document_get models 1 context_window &&
      [[ $ZJSON_TYPE == number ]] || exit 1
    ;;
  project)
    zjson_parse_document "$catalog" &&
      zjson_document_get models && [[ $ZJSON_TYPE == '[' ]] || exit 1
    rows=$ZJSON_DOCUMENT_SIZE
    for (( i=1; i<=rows; ++i )); do
      for field in slug context_window effective_context_window_percent auto_compact_token_limit; do
        zjson_document_get models "$i" "$field"
        case $? in
          0) projected+=( "$ZJSON_TYPE" "$REPLY" ) ;;
          3) projected+=( '' '' ) ;;
          *) exit 1 ;;
        esac
      done
    done
    ;;
esac
typeset -F elapsed=$(( (EPOCHREALTIME - started) * 1000 ))
if (( $# == 1 )); then
  case $1 in
    index|point) [[ $REPLY == 200000 ]] || exit 1 ;;
    project)
      (( rows == 40 && ${#projected} == 320 )) || exit 1
      [[ $projected[1] == string && $projected[2] == model-1 &&
         $projected[4] == 200000 && $projected[6] == 95 && -z $projected[7] &&
         $projected[314] == model-40 ]] || exit 1 ;;
  esac
fi
printf '%s\t%d\t%.2f\n' "$1" "${#catalog}" "$elapsed"
