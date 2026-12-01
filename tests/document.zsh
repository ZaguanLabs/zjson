# A read from the index must match the typed value from the ordinary decoders.
assert_document_value() {
  local expected_value=$1 expected_type=$2
  shift 2
  zjson_document_get "$@"
  assert_ok $? "document lookup: ${(j:/:)@}"
  assert_eq "$expected_type" "$ZJSON_TYPE" "document type: ${(j:/:)@}"
  assert_eq "$expected_value" "$REPLY" "document value: ${(j:/:)@}"
}

() {
  local efforts='[ { "reasoningEffort":"me\u0064ium" } ]'
  local rows='[{"model":"é","hidden":false,"inputModalities":["text","image"],"supportedReasoningEfforts":'$efforts'},{"model":"two","hidden":true}]'
  local cursor wire field row
  local -a entries
  local -i i
  for cursor in null '"after\"page"'; do
    wire='{"id":-0.30e+5,"result":{"data":'$rows',"nextCursor":'$cursor'}}'
    zjson_parse_document "$wire"
    assert_ok $? 'index a response envelope'
    assert_eq 0 "${#ZJSON_CHARS}" 'index releases tokenizer bytes'
    zjson_parse_object "$wire" || return 1
    assert_document_value "$ZJSON_OBJECT[id]" "$ZJSON_OBJECT_TYPES[id]" id
    zjson_parse_object "$ZJSON_OBJECT[result]" || return 1
    assert_document_value "$ZJSON_OBJECT[nextCursor]" "$ZJSON_OBJECT_TYPES[nextCursor]" result nextCursor
    assert_document_value "$ZJSON_OBJECT[data]" '[' result data
    assert_eq 2 "$ZJSON_DOCUMENT_SIZE" 'row count'
    zjson_parse_array "$ZJSON_OBJECT[data]" || return 1
    entries=( "${ZJSON_ARRAY[@]}" )
    i=0
    for row in "${entries[@]}"; do
      (( ++i ))
      zjson_parse_object "$row" || return 1
      for field in "${ZJSON_OBJECT_KEYS[@]}"; do
        assert_document_value "$ZJSON_OBJECT[$field]" "$ZJSON_OBJECT_TYPES[$field]" result data "$i" "$field"
      done
    done
    assert_document_value medium string result data 1 supportedReasoningEfforts 1 reasoningEffort
    assert_document_value image string result data 1 inputModalities 2
  done

  zjson_parse_document '{"method":"event","params":null}' || return 1
  zjson_document_get id
  assert_eq 3 $? 'notification has no id'
  assert_eq document_not_found "$ZJSON_ERROR_CODE" 'missing member code'
  assert_eq '' "$REPLY$ZJSON_TYPE" 'missing lookup clears value and type'
  assert_document_value null null params
  assert_eq '' "$ZJSON_ERROR_CODE" 'later successful read clears error'

  wire=' { "x":{"old":0},"\u0078":{"new":1},"":{},"\u0000":"\u0000","/a~1":"\ud800","$(name=bad)[*]":"", "01":"01" } '
  local name=ok
  zjson_parse_document "$wire" || return 1
  assert_document_value "${wire[2,-2]}" '{'
  assert_eq 6 "$ZJSON_DOCUMENT_SIZE" 'duplicate counts as one member'
  assert_document_value 1 number x new
  assert_eq 0 "$ZJSON_DOCUMENT_SIZE" 'scalar size'
  zjson_document_get x old
  assert_eq 3 $? 'replaced object hides its old children'
  assert_document_value '{}' '{' ''
  assert_eq 0 "$ZJSON_DOCUMENT_SIZE" 'empty object size'
  assert_document_value $'\0' string $'\0'
  assert_document_value $'\xef\xbf\xbd' string '/a~1'
  assert_document_value '' string '$(name=bad)[*]'
  assert_document_value 01 string 01
  assert_eq ok "$name" 'keys remain data'

  zjson_parse_document $'\n  [ [] ]' || return 1
  zjson_validate '0' || return 1
  for field in 0 01 -1 'name=bad' 99999999999999999999999999; do
    zjson_document_get "$field"
    assert_eq 3 $? 'array subscript must match its decimal spelling'
    assert_eq '4 2 3' "$ZJSON_ERROR_OFFSET $ZJSON_ERROR_LINE $ZJSON_ERROR_COLUMN" 'resolution uses saved document location'
  done
  assert_eq ok "$name" 'array segment never enters arithmetic'
  assert_document_value '[]' '[' 1
  assert_eq 0 "$ZJSON_DOCUMENT_SIZE" 'empty array size'

  local deep="${(pl:128::[:)}0${(pl:128::]:)}" diagnostic
  zjson_parse_document "$deep"
  assert_ok $? 'index accepts 128 levels'
  for wire in '' '{"good":1,"skip":[1,]}' '{"skip":{"x":"\q"}}' $'{"skip":"\xff"}' \
              '{"a":}' '{"x":1,"x":[}' '{"a":1} []' "[$deep]"; do
    zjson_validate "$wire"
    assert_eq 1 $? 'baseline rejects malformed input'
    diagnostic="$ZJSON_ERROR_CODE $ZJSON_ERROR_OFFSET $ZJSON_ERROR_LINE $ZJSON_ERROR_COLUMN"
    zjson_parse_document "$wire"
    assert_eq 1 $? 'index rejects same malformed input'
    assert_eq "$diagnostic" "$ZJSON_ERROR_CODE $ZJSON_ERROR_OFFSET $ZJSON_ERROR_LINE $ZJSON_ERROR_COLUMN" 'index diagnostic matches validation'
    assert_eq '' "$REPLY$ZJSON_TYPE" 'parse failure clears value and type'
    zjson_document_get
    assert_eq 3 $? 'failed parse leaves no readable root'
    assert_eq document_unavailable "$ZJSON_ERROR_CODE" 'unavailable differs from missing member'
  done
  zjson_parse_document '"scalar"'
  assert_ok $? 'index recovers after failure'
  assert_document_value scalar string
  zjson_parse_document
  assert_eq 2 $? 'missing document argument invalidates index'
  zjson_document_get
  assert_eq 3 $? 'usage error invalidates previous document'
} || return 1

# Count calls through the actual tokenizer. The index costs one validation
# walk regardless of the number of reads. Isolate the wrapper in a subshell.
(
  local -i calls=0 expected_calls
  local wire='{"a":[1,{"b":"v"}]}'
  functions -c zjson_next _test_original_next || exit 1
  zjson_next() {
    (( ++calls ))
    _test_original_next
  }
  zjson_validate "$wire" || exit 1
  expected_calls=$calls
  calls=0
  zjson_parse_document "$wire" || exit 1
  zjson_document_get a || exit 1
  zjson_document_get a 2 b || exit 1
  zjson_document_get || exit 1
  (( calls == expected_calls ))
)
assert_ok $? 'building and reading the index uses one tokenizer pass'

() {
  setopt shwordsplit ksharrays globsubst rcexpandparam
  unsetopt multibyte
  local before="$-" key=caller edge=caller node=caller
  zjson_parse_document '{"a b":[{"[*]":"v"}]}' || return 1
  zjson_document_get 'a b' 1 '[*]' || return 1
  assert_eq v "$REPLY" 'document lookup under hostile options'
  assert_eq "$before" "$-" 'document APIs preserve options'
  assert_eq 'caller caller caller' "$key $edge $node" 'document APIs preserve caller locals'
} || return 1
