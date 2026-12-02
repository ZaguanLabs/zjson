# SPDX-License-Identifier: Apache-2.0

# Walk the source in bounded scalar frames. Splitting at quote bytes in one
# native expansion lets the scanner validate long strings without making a
# byte array. String scanning determines which of those quotes are escaped.
_zjson_index_refill() {
  local chunk
  _zjson_read_window "$ZJSON_POS" "$(( _zjson_index_frame_size - _zjson_window_size ))"
  _zjson_frames=( "${(@ps:\x22:)chunk}" )
  _zjson_frame_count=${#_zjson_frames}
  _zjson_frame=1
  _zjson_frame_end=$(( ZJSON_POS - 1 + ${#chunk} ))
  _zjson_structure=${_zjson_frames[1]}
  # The absolute start of the next quote or end of this frame.
  _zjson_structure_end=$(( ZJSON_POS + ${#_zjson_structure} ))
}

_zjson_index_begin() {
  _zjson_reset_tokenizer
  ZJSON_SOURCE="$1"
  ZJSON_LEN=${#1}
  _zjson_index_refill
  _zjson_index_next
}

# Successful ASCII structure needs no UTF-8 pass. The ordinary window
# tokenizer requires prevalidated input. On parse failure a full UTF-8
# check also preserves encoding-error precedence over JSON syntax errors.
_zjson_index_validate_source() {
  (( _zjson_index_utf8_checked )) && return 0
  _zjson_index_utf8_checked=1
  _zjson_validate_windows
}

# ZJSON_POS points just after the opening quote. In a valid raw string part,
# an odd trailing backslash escapes the quote separating it from the next part.
_zjson_index_string() {
  local raw masked cached
  local -i start=$ZJSON_POS first_part=1 length
  while true; do
    if (( _zjson_frame + 1 >= _zjson_frame_count )); then
      # Realign the frame to the unfinished part before falling back to
      # the byte scanner for a string that exceeds the frame size.
      (( _zjson_frame_end < ZJSON_LEN &&
         _zjson_frame_end - ZJSON_POS + 1 < _zjson_index_frame_size )) || break
      _zjson_index_refill
      _zjson_frame=0
      continue
    fi
    raw=${_zjson_frames[++_zjson_frame]}
    length=${#raw}
    (( ZJSON_POS += length + 1 ))
    # Repeated instruction fragments can be checked once. A hit matches
    # every byte, including the backslash that may escape the next quote.
    cached=''
    if (( length >= 512 )); then
      cached=${_zjson_index_valid_parts[$raw]-}
    fi
    if [[ -z $cached ]]; then
      cached=closed
      if [[ $raw == *[\\$'\0'-$'\37'$'\x80'-$'\xff']* ]]; then
        if (( ! _zjson_index_utf8_checked )) &&
           [[ $raw == *[$'\x80'-$'\xff']* ]] && ! _zjson_utf8_valid "$raw"; then
          return 1
        fi
        # Pair backslashes before testing simple escapes and quote parity.
        # Unicode escapes and errors fall through to the regular scanner.
        masked="${(pj:aa:)${(@ps:\x5c\x5c:)raw}}"
        [[ $masked != *\\[^\"/bfnrt]* && $masked != *[$'\0'-$'\37']* ]] || break
        if [[ $masked == *'\' ]]; then
          cached=escaped
        fi
      fi
      if (( length >= 512 && length + _zjson_index_cache_bytes <= 131072 )); then
        _zjson_index_valid_parts[$raw]=$cached
        (( _zjson_index_cache_bytes += length ))
      fi
    fi
    if [[ $cached == escaped ]]; then
      first_part=0
      continue
    fi

    _zjson_index_raw=''
    (( first_part )) && _zjson_index_raw=$raw
    _zjson_structure=${_zjson_frames[++_zjson_frame]}
    _zjson_structure_end=$(( ZJSON_POS + ${#_zjson_structure} ))
    return 0
  done

  # Strings crossing a frame, Unicode escapes and errors fall back to the
  # shared scanner, starting at the opening quote to retain byte offsets.
  _zjson_index_raw=''
  ZJSON_POS=$start
  _zjson_index_validate_source || return 1
  _zjson_load_window "$ZJSON_POS"
  _zjson_window_string 0 || return 1
  _zjson_index_refill
}

# An optional separator is part of the grammar, followed by one token. A
# comma request can also stop at the current container's closing delimiter.
_zjson_index_next() {
  if (( $# )); then
    (( $# == 1 )) || _zjson_index_comma=1
    if (( ! _zjson_index_window )) && [[ $_zjson_structure == "$1"* ]]; then
      _zjson_structure=${_zjson_structure##"$1"[$' \t\r\n']#}
      (( ZJSON_POS = _zjson_structure_end - ${#_zjson_structure} ))
    else
      _zjson_index_next || return 1
      if [[ $ZJSON_TOKEN_TYPE != "$1" ]]; then
        if [[ $ZJSON_TOKEN_TYPE == "${2:-}" ]]; then
          _zjson_index_comma=0
          return 0
        fi
        case ${2:-} in
          '') _zjson_fail expected_colon "expected colon" ;;
          '}') _zjson_fail expected_object_separator "expected comma or closing brace" ;;
          ']') _zjson_fail expected_array_separator "expected comma or closing bracket" ;;
        esac
        return 1
      fi
    fi
  fi
  if (( _zjson_index_window )); then
    zjson_next
    return
  fi
  local token

  # Refill before reading the last part so a number or literal at the end of
  # a frame is never mistaken for a complete token.
  if (( _zjson_frame == _zjson_frame_count && _zjson_frame_end < ZJSON_LEN &&
        ${#_zjson_structure} <= 512 )); then
    _zjson_index_refill
  fi
  # A long run of structural tokens would repeatedly copy the same tail.
  # From here the byte-window tokenizer can take over the rest of the walk.
  if (( ${#_zjson_structure} > 512 )); then
    _zjson_index_validate_source || return 1
    _zjson_index_window=1
    _zjson_index_raw=''
    _zjson_frames=() _zjson_structure='' _zjson_index_valid_parts=()
    _zjson_load_window "$ZJSON_POS"
    zjson_next
    return
  fi
  if [[ $_zjson_structure == [$' \t\r\n']* ]]; then
    _zjson_structure=${_zjson_structure##[$' \t\r\n']#}
    (( ZJSON_POS = _zjson_structure_end - ${#_zjson_structure} ))
  fi
  ZJSON_TOKEN_START=$ZJSON_POS
  ZJSON_TOKEN_VALUE=''
  if [[ -z $_zjson_structure ]]; then
    if (( _zjson_frame == _zjson_frame_count )); then
      ZJSON_TOKEN_TYPE=eof
      return 0
    fi
    (( ++ZJSON_POS ))
    if (( _zjson_frame + 1 < _zjson_frame_count )); then
      token=${_zjson_frames[_zjson_frame+1]}
      if (( ${#token} <= 128 )) && [[ $token != *[\\$'\0'-$'\37'$'\x80'-$'\xff']* ]]; then
        ZJSON_TOKEN_VALUE=$token
        (( ZJSON_POS += ${#token} + 1, _zjson_frame += 2 ))
        _zjson_structure=${_zjson_frames[_zjson_frame]}
        _zjson_structure_end=$(( ZJSON_POS + ${#_zjson_structure} ))
        ZJSON_TOKEN_TYPE=string
        return 0
      fi
    fi
    _zjson_index_string || return 1
    ZJSON_TOKEN_TYPE=string
    return 0
  fi

  token=${_zjson_structure[1]}
  case $token in
    '{'|'}'|'['|']'|':'|',')
      ZJSON_TOKEN_TYPE=$token
      _zjson_structure=${_zjson_structure[2,-1]}
      (( ++ZJSON_POS ))
      return 0
      ;;
    -|[0-9])
      token=${_zjson_structure%%[^0-9eE+.-]*}
      [[ $token == ${~_zjson_number_pattern} ]] || {
        _zjson_fail invalid_number "invalid JSON number"
        return 1
      }
      ZJSON_TOKEN_TYPE=number
      ;;
    [tfn])
      token=${_zjson_structure%%[^[:alpha:]]*}
      case $token in
        true|false|null) ZJSON_TOKEN_TYPE=$token ;;
        *) _zjson_fail invalid_literal "invalid JSON literal"; return 1 ;;
      esac
      ;;
    *) _zjson_fail unexpected_character "unexpected JSON character at byte $ZJSON_POS"; return 1 ;;
  esac
  ZJSON_TOKEN_VALUE=$token
  local -i consumed=${#token}
  (( ZJSON_POS += consumed ))
  _zjson_structure=${_zjson_structure[consumed+1,-1]}
}

_zjson_decode_index_key() {
  if (( _zjson_index_window )); then
    _zjson_decode_lookup_string
    return
  fi
  local REPLY=$_zjson_index_raw
  if [[ -z $REPLY ]] && (( ZJSON_POS > ZJSON_TOKEN_START + 2 )); then
    REPLY=${ZJSON_SOURCE[ZJSON_TOKEN_START+1,ZJSON_POS-2]}
  fi
  if [[ $REPLY == *'\'* ]]; then
    _zjson_decode_fragment "$REPLY" || return 1
  fi
  ZJSON_TOKEN_VALUE=$REPLY
}
