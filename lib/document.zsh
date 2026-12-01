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

# Byte offsets identify individual values, even when a member is repeated.
# A child link starts with its parent's decimal offset and one delimiter, so
# the rest of the key can contain arbitrary decoded bytes.
_zjson_index_value() {
  if (( $# )); then
    local edge="$_zjson_document_parent/$1"
    if (( ! ${+_zjson_document_children[$edge]} )); then
      (( ++_zjson_document_sizes[$_zjson_document_parent] ))
    fi
    _zjson_document_children[$edge]=$ZJSON_TOKEN_START
  fi
  local -i _zjson_document_parent=$ZJSON_TOKEN_START
  _zjson_document_types[$_zjson_document_parent]=$ZJSON_TOKEN_TYPE
  case $ZJSON_TOKEN_TYPE in
    '['|'{')
      _zjson_walk_container _zjson_index_value "$_zjson_document_next" "$_zjson_document_key" || return 1
      # Keep the inclusive end offset. Copy raw JSON only when requested.
      _zjson_document_values[$_zjson_document_parent]=$(( ZJSON_POS - 1 ))
      ;;
    string)
      if [[ -z $_zjson_document_key ]]; then
        _zjson_document_values[$_zjson_document_parent]=$ZJSON_TOKEN_VALUE
      elif (( ZJSON_POS - ZJSON_TOKEN_START == 2 )) ||
           [[ -n $_zjson_index_raw && ${#_zjson_index_raw} -le 128 && $_zjson_index_raw != *'\'* ]]; then
        # A short unescaped value is ready to copy from the current frame.
        _zjson_document_values[$_zjson_document_parent]=$_zjson_index_raw
      else
        _zjson_document_types[$_zjson_document_parent]=raw_string
        _zjson_document_values[$_zjson_document_parent]=$(( ZJSON_POS - 1 ))
      fi
      ;;
    number|true|false|null)
      _zjson_document_values[$_zjson_document_parent]=$ZJSON_TOKEN_VALUE
      ;;
    *) _zjson_fail expected_value "expected JSON value"; return 1 ;;
  esac
  "$_zjson_document_next"
}

zjson_parse_document() {
  emulate -L zsh
  setopt nomultibyte
  local -i _zjson_depth=0 root
  REPLY='' ZJSON_TYPE='' ZJSON_DOCUMENT_SIZE=0
  _zjson_clear_document
  local _zjson_document_next=zjson_next _zjson_document_key=''
  {
    if (( $# == 1 && ${#1} > 32768 )); then
      setopt extendedglob
      _zjson_document_next=_zjson_index_next
      _zjson_document_key=_zjson_decode_index_key
      local -i _zjson_window_size=32768 _zjson_window_base=0 _zjson_previous_end=0
      local -i _zjson_page_base=0 _zjson_page_end=0
      local _zjson_page=''
      local -a _zjson_frames=()
      local -i _zjson_index_frame_size=65536
      local -i _zjson_frame=1 _zjson_frame_end=0 _zjson_frame_count=0
      local -i _zjson_index_window=0 _zjson_index_utf8_checked=0
      local _zjson_structure='' _zjson_last_raw='' _zjson_index_raw=''
      _zjson_index_begin "$1" || return 1
    else
      zjson_begin "$@" || return $?
    fi
    root=$ZJSON_TOKEN_START
    _zjson_index_value || return 1
    [[ $ZJSON_TOKEN_TYPE == eof ]] || { _zjson_fail trailing_content "trailing content after JSON value"; return 1; }
    _zjson_document_source=$ZJSON_SOURCE
    _zjson_document_root=$root
  } always {
    ZJSON_CHARS=()
    if (( ! _zjson_document_root )); then
      [[ -z $_zjson_document_key ]] || _zjson_index_validate_source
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
