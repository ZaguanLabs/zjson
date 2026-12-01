# Sourced by run.zsh. Both paths collect the same ordered (type, value) pairs.
bench_catalog_reparse() {
  local field row tiers tier
  local -i i
  local -a rows
  projection=()
  zjson_parse_object "$1" || return 1
  projection+=( "$ZJSON_OBJECT_TYPES[id]" "$ZJSON_OBJECT[id]" )
  zjson_parse_object "$ZJSON_OBJECT[result]" || return 1
  projection+=( "$ZJSON_OBJECT_TYPES[nextCursor]" "$ZJSON_OBJECT[nextCursor]" )
  zjson_parse_array "$ZJSON_OBJECT[data]" || return 1
  rows=( "${ZJSON_ARRAY[@]}" )
  for row in "${rows[@]}"; do
    zjson_parse_object "$row" || return 1
    for field in model hidden isDefault; do
      projection+=( "$ZJSON_OBJECT_TYPES[$field]" "$ZJSON_OBJECT[$field]" )
    done
    if [[ $ZJSON_OBJECT_TYPES[isDefault] == true ]]; then
      projection+=( "$ZJSON_OBJECT_TYPES[supportedReasoningEfforts]" "$ZJSON_OBJECT[supportedReasoningEfforts]" )
    fi
    tiers=$ZJSON_OBJECT[serviceTiers]
    zjson_parse_array "$ZJSON_OBJECT[inputModalities]" || return 1
    for (( i=1; i<=${#ZJSON_ARRAY}; ++i )); do
      projection+=( "$ZJSON_ARRAY_TYPES[i]" "$ZJSON_ARRAY[i]" )
    done
    zjson_parse_array "$tiers" || return 1
    for tier in "${ZJSON_ARRAY[@]}"; do
      zjson_parse_object "$tier" || return 1
      projection+=( "$ZJSON_OBJECT_TYPES[id]" "$ZJSON_OBJECT[id]" )
    done
  done
}

bench_catalog_document() {
  local field
  local -i i j nrows noptions
  local -a row
  projection=()
  zjson_parse_document "$1" || return 1
  zjson_document_get id || return 1
  projection+=( "$ZJSON_TYPE" "$REPLY" )
  zjson_document_get result nextCursor || return 1
  projection+=( "$ZJSON_TYPE" "$REPLY" )
  zjson_document_get result data || return 1
  nrows=$ZJSON_DOCUMENT_SIZE
  for (( i=1; i<=nrows; ++i )); do
    row=(result data "$i")
    for field in model hidden isDefault; do
      zjson_document_get "${row[@]}" "$field" || return 1
      projection+=( "$ZJSON_TYPE" "$REPLY" )
    done
    if [[ $ZJSON_TYPE == true ]]; then
      zjson_document_get "${row[@]}" supportedReasoningEfforts || return 1
      projection+=( "$ZJSON_TYPE" "$REPLY" )
    fi
    for field in inputModalities serviceTiers; do
      zjson_document_get "${row[@]}" "$field" || return 1
      noptions=$ZJSON_DOCUMENT_SIZE
      for (( j=1; j<=noptions; ++j )); do
        if [[ $field == serviceTiers ]]; then
          zjson_document_get "${row[@]}" "$field" "$j" id || return 1
        else
          zjson_document_get "${row[@]}" "$field" "$j" || return 1
        fi
        projection+=( "$ZJSON_TYPE" "$REPLY" )
      done
    done
  done
}

() {
  local -i i
  local -a rows projection expected
  local document default hidden
  for (( i=1; i<=16; ++i )); do
    default=false hidden=false
    (( i == 3 )) && default=true
    (( i % 4 == 0 )) && hidden=true
    rows+=( '{"model":"fixture-'$i'","hidden":'$hidden',"isDefault":'$default',"inputModalities":["text","image"],"serviceTiers":[{"id":"priority"}],"supportedReasoningEfforts":[ { "reasoningEffort":"medium","description":"Balanced effort" } ]}' )
  done
  document='{"id":3,"result":{"nextCursor":"page\"two","data":['"${(j:,:)rows}"']}}'
  bench_catalog_reparse "$document" || return 1
  expected=( "${projection[@]}" )
  bench_catalog_document "$document" || return 1
  (( ${#expected} == ${#projection} )) || return 1
  for (( i=1; i<=${#expected}; ++i )); do
    [[ $expected[i] == "$projection[i]" ]] || { print -ru2 -- "catalog projection differs at $i"; return 1; }
  done
  bench catalog-16 bench_catalog_reparse "$document" || return 1
  bench catalog-16 bench_catalog_document "$document"
}
