" Finagle/Linkerd delegation tables: `/prefix => /dest | /fallback;`
if exists("b:current_syntax")
  finish
endif

syn match dtabOperator "[|&*]"
syn match dtabNumber "\d*\.\=\d\+"
" Special leaves: ! (fail), ~ (neg), $ (empty)
syn match dtabLeaf "[!~$]"
syn match dtabParen "[()]"
syn match dtabArrow "=>"
syn match dtabTerminator ";"
syn match dtabPath "/[A-Za-z0-9_:.#$%*\\/-]*"
" A path directly before `=>` is a dentry's prefix
syn match dtabPrefix "/[A-Za-z0-9_:.#$%*\\/-]*\ze\s*=>"
syn match dtabComment "^\s*#.*$"

hi def link dtabComment Comment
hi def link dtabPrefix Identifier
hi def link dtabPath String
hi def link dtabArrow Operator
hi def link dtabOperator Operator
hi def link dtabTerminator Delimiter
hi def link dtabNumber Number
hi def link dtabLeaf Constant
hi def link dtabParen Delimiter

let b:current_syntax = "dtab"
