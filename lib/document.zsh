# SPDX-License-Identifier: Apache-2.0

typeset -gi ZJSON_DOCUMENT_SIZE=0 _zjson_document_root=0
typeset -g _zjson_document_source=''
typeset -gA _zjson_document_children=() _zjson_document_types=()
typeset -gA _zjson_document_values=() _zjson_document_sizes=()

_zjson_clear_document() {
  _zjson_document_root=0
  _zjson_document_source=''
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
      _zjson_walk_container _zjson_index_value || return 1
      # Keep the inclusive end offset. Copy raw JSON only when requested.
      _zjson_document_values[$_zjson_document_parent]=$(( ZJSON_POS - 1 ))
      ;;
    string|number|true|false|null)
      _zjson_document_values[$_zjson_document_parent]=$ZJSON_TOKEN_VALUE
      ;;
    *) _zjson_fail expected_value "expected JSON value"; return 1 ;;
  esac
  zjson_next
}

zjson_parse_document() {
  emulate -L zsh
  setopt nomultibyte
  local -i _zjson_depth=0 root
  REPLY='' ZJSON_TYPE='' ZJSON_DOCUMENT_SIZE=0
  _zjson_clear_document
  {
    zjson_begin "$@" || return $?
    root=$ZJSON_TOKEN_START
    _zjson_index_value || return 1
    [[ $ZJSON_TOKEN_TYPE == eof ]] || { _zjson_fail trailing_content "trailing content after JSON value"; return 1; }
    _zjson_document_source=$ZJSON_SOURCE
    _zjson_document_root=$root
  } always {
    ZJSON_CHARS=()
    (( _zjson_document_root )) || _zjson_clear_document
  }
  return 0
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
      local ZJSON_SOURCE=$_zjson_document_source
      _zjson_fail document_not_found "no child at the requested document path" "$node" 3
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
  else
    REPLY=${_zjson_document_values[$node]}
  fi
}
