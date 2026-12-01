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
  local raw masked
  local -i start=$ZJSON_POS first_part=1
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
    ZJSON_POS=$(( ZJSON_POS + ${#raw} + 1 ))
    if (( ${#raw} < 1024 )) || [[ $raw != "$_zjson_last_raw" ]]; then
      if [[ $raw == *[\\$'\0'-$'\37'$'\x80'-$'\xff']* ]]; then
        if (( ! _zjson_index_utf8_checked )) &&
           [[ $raw == *[$'\x80'-$'\xff']* ]] && ! _zjson_utf8_valid "$raw"; then
          return 1
        fi
        # The split consumes backslash pairs in source order. A remaining
        # backslash must introduce a simple escape. Unicode escapes and
        # errors use the regular scanner below.
        masked="${(pj:aa:)${(@ps:\x5c\x5c:)raw}}"
        [[ $masked != *\\[^\"/bfnrt]* && $masked != *[$'\0'-$'\37']* ]] || break
        if [[ $masked == *'\' ]]; then
          first_part=0
          continue
        fi
      fi
      # Cache only complete parts with an unescaped closing quote.
      (( ${#raw} >= 1024 )) && _zjson_last_raw=$raw
    fi

    _zjson_index_raw=''
    (( first_part )) && _zjson_index_raw=$raw
    _zjson_structure=${_zjson_frames[++_zjson_frame]}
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

_zjson_index_next() {
  if (( _zjson_index_window )); then
    zjson_next
    return
  fi
  local whitespace=$'[ \t\r\n]' token tail
  local -i consumed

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
    _zjson_frames=() _zjson_structure='' _zjson_last_raw=''
    _zjson_load_window "$ZJSON_POS"
    zjson_next
    return
  fi
  if [[ $_zjson_structure == ${~whitespace}* ]]; then
    tail=${_zjson_structure##${~whitespace}#}
    (( ZJSON_POS += ${#_zjson_structure} - ${#tail} ))
    _zjson_structure=$tail
  fi
  ZJSON_TOKEN_START=$ZJSON_POS
  ZJSON_TOKEN_VALUE=''
  if [[ -z $_zjson_structure ]]; then
    if (( _zjson_frame == _zjson_frame_count )); then
      ZJSON_TOKEN_TYPE=eof
      return 0
    fi
    (( ++ZJSON_POS ))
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
  consumed=${#token}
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
