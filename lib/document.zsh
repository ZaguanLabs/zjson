# SPDX-License-Identifier: Apache-2.0

typeset -gi ZJSON_DOCUMENT_SIZE=0 _zjson_document_root=0
typeset -g _zjson_document_source=''
typeset -gA _zjson_document_children=() _zjson_document_types=()
typeset -gA _zjson_document_values=() _zjson_document_sizes=()
typeset -gi _zjson_document_multiline=-1 _zjson_document_last_offset=1
typeset -gi _zjson_document_last_line=1 _zjson_document_last_column=1

_zjson_clear_document() {
  _zjson_document_root=0
  _zjson_document_source=''
  _zjson_document_multiline=-1 _zjson_document_last_offset=1
  _zjson_document_last_line=1 _zjson_document_last_column=1
  _zjson_document_children=() _zjson_document_types=()
  _zjson_document_values=() _zjson_document_sizes=()
}

# The framed lexer consumes a separator together with the following token.
# Keep the closing token current so indexed spans retain exact ends.
_zjson_index_container() {
  local open=$ZJSON_TOKEN_TYPE close=']' key
  local -i index=0 _zjson_index_comma=0 _zjson_depth=$(( _zjson_depth + 1 ))
  (( _zjson_depth <= 128 )) || { _zjson_fail nesting_limit "JSON nesting exceeds 128 containers"; return 1; }
  [[ $open != '{' ]] || close='}'
  _zjson_index_next || return 1
  while [[ $ZJSON_TOKEN_TYPE != "$close" ]]; do
    if [[ $open == '{' ]]; then
      [[ $ZJSON_TOKEN_TYPE == string ]] || { _zjson_fail expected_key "expected object key"; return 1; }
      if [[ -z $ZJSON_TOKEN_VALUE ]] && (( ZJSON_POS - ZJSON_TOKEN_START != 2 )); then
        _zjson_decode_index_key || return 1
      fi
      key=$ZJSON_TOKEN_VALUE
      _zjson_index_next ':' || return 1
    else
      key=$(( ++index ))
    fi
    _zjson_index_value "$key" || return 1
    _zjson_index_next , "$close" || return 1
    if (( _zjson_index_comma )) && [[ $ZJSON_TOKEN_TYPE == "$close" ]]; then
      _zjson_fail trailing_comma "trailing comma in JSON container"
      return 1
    fi
  done
  return 0
}

# Byte offsets identify individual values, even when a member is repeated.
# A child link starts with its parent's decimal offset and one delimiter, so
# the rest of the key can contain arbitrary decoded bytes.
# The framed walker owns separators. The token walker expects one lookahead.
_zjson_index_value() {
  if (( $# )); then
    local edge="$_zjson_document_parent/$1"
    if (( ! ${+_zjson_document_children[$edge]} )); then
      (( ++_zjson_document_sizes[$_zjson_document_parent] ))
    fi
    _zjson_document_children[$edge]=$ZJSON_TOKEN_START
  fi
  _zjson_document_types[$ZJSON_TOKEN_START]=$ZJSON_TOKEN_TYPE
  case $ZJSON_TOKEN_TYPE in
    '['|'{')
      local -i _zjson_document_parent=$ZJSON_TOKEN_START
      if (( _zjson_document_framed )); then
        _zjson_index_container || return 1
      else
        _zjson_walk_container _zjson_index_value || return 1
      fi
      _zjson_document_values[$_zjson_document_parent]=$(( ZJSON_POS - 1 ))
      ;;
    string)
      if (( ! _zjson_document_framed )) || [[ -n $ZJSON_TOKEN_VALUE ]] ||
         (( ZJSON_POS - ZJSON_TOKEN_START == 2 )); then
        _zjson_document_values[$ZJSON_TOKEN_START]=$ZJSON_TOKEN_VALUE
      else
        _zjson_document_types[$ZJSON_TOKEN_START]=raw_string
        _zjson_document_values[$ZJSON_TOKEN_START]=$(( ZJSON_POS - 1 ))
      fi
      ;;
    number|true|false|null)
      _zjson_document_values[$ZJSON_TOKEN_START]=$ZJSON_TOKEN_VALUE
      ;;
    *) _zjson_fail expected_value "expected JSON value"; return 1 ;;
  esac
  (( _zjson_document_framed )) || zjson_next
}

zjson_parse_document() {
  emulate -L zsh
  setopt nomultibyte
  local -i _zjson_depth=0 root
  REPLY='' ZJSON_TYPE='' ZJSON_DOCUMENT_SIZE=0
  _zjson_clear_document
  local -i _zjson_document_framed=0
  {
    if (( $# == 1 && ${#1} > 32768 )); then
      setopt extendedglob
      _zjson_document_framed=1
      local -i _zjson_window_size=32768 _zjson_window_base=0 _zjson_previous_end=0
      local -i _zjson_page_base=0 _zjson_page_end=0 _zjson_page_size=131072
      local _zjson_page=''
      local -a _zjson_frames=()
      local -A _zjson_index_valid_parts=()
      local -i _zjson_index_cache_bytes=0
      local -i _zjson_index_frame_size=65536
      local -i _zjson_structure_end=0 _zjson_frame=1 _zjson_frame_end=0 _zjson_frame_count=0
      local -i _zjson_index_window=0 _zjson_index_utf8_checked=0
      local _zjson_structure='' _zjson_index_raw=''
      _zjson_index_begin "$1" || return 1
    else
      zjson_begin "$@" || return $?
    fi
    root=$ZJSON_TOKEN_START
    _zjson_index_value || return 1
    (( ! _zjson_document_framed )) || _zjson_index_next || return 1
    [[ $ZJSON_TOKEN_TYPE == eof ]] || { _zjson_fail trailing_content "trailing content after JSON value"; return 1; }
    _zjson_document_source=$ZJSON_SOURCE
    _zjson_document_root=$root
  } always {
    ZJSON_CHARS=()
    if (( ! _zjson_document_root )); then
      (( ! _zjson_document_framed )) || _zjson_index_validate_source
      _zjson_clear_document
    fi
  }
  return 0
}

# Missing optional fields are common in record arrays. A single-line source
# gives the column directly. For ordered lookups in a multiline source, reuse
# the last location and count only the LF bytes since then.
_zjson_document_missing() {
  local -i offset=$1 start=1 line=1 column=1
  if (( _zjson_document_multiline < 0 )); then
    _zjson_document_multiline=0
    [[ $_zjson_document_source != *$'\n'* ]] || _zjson_document_multiline=1
  fi
  if (( _zjson_document_multiline )); then
    if (( offset >= _zjson_document_last_offset )); then
      start=$_zjson_document_last_offset
      line=$_zjson_document_last_line column=$_zjson_document_last_column
    fi
    if (( offset > start )); then
      local prefix=${_zjson_document_source[start,offset-1]}
      local -a lines=( "${(@ps:\n:)prefix}" )
      if (( ${#lines} > 1 )); then
        (( line += ${#lines} - 1 ))
        column=1
      fi
      (( column += ${#lines[-1]} ))
    fi
    _zjson_document_last_offset=$offset
    _zjson_document_last_line=$line _zjson_document_last_column=$column
  else
    column=$offset
  fi
  ZJSON_ERROR_CODE=document_not_found
  ZJSON_ERROR="no child at the requested document path"
  ZJSON_ERROR_OFFSET=$offset ZJSON_ERROR_LINE=$line ZJSON_ERROR_COLUMN=$column
  return 3
}

zjson_document_get() {
  emulate -L zsh
  setopt nomultibyte
  REPLY='' ZJSON_TYPE='' ZJSON_DOCUMENT_SIZE=0
  (( _zjson_document_root )) || { _zjson_fail document_unavailable "no parsed document" 0 3; return 3; }
  local -i node=$_zjson_document_root end
  local key edge
  for key in "$@"; do
    edge="$node/$key"
    if (( ! ${+_zjson_document_children[$edge]} )); then
      _zjson_document_missing "$node"
      return 3
    fi
    node=${_zjson_document_children[$edge]}
  done
  ZJSON_ERROR='' ZJSON_ERROR_CODE=''
  ZJSON_ERROR_OFFSET=0 ZJSON_ERROR_LINE=0 ZJSON_ERROR_COLUMN=0
  ZJSON_TYPE=${_zjson_document_types[$node]}
  ZJSON_DOCUMENT_SIZE=${_zjson_document_sizes[$node]:-0}
  if [[ $ZJSON_TYPE == '[' || $ZJSON_TYPE == '{' ]]; then
    end=${_zjson_document_values[$node]}
    REPLY=${_zjson_document_source[node,end]}
  elif [[ $ZJSON_TYPE == raw_string ]]; then
    ZJSON_TYPE=string
    end=${_zjson_document_values[$node]}
    REPLY=${_zjson_document_source[node+1,end-1]}
    if [[ $REPLY == *'\'* ]]; then
      _zjson_decode_fragment "$REPLY" || return 1
    fi
  else
    REPLY=${_zjson_document_values[$node]}
  fi
}
