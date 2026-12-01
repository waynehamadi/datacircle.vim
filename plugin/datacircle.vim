" datacircle.vim: find the best GTM APIs from Vim, with Datacircle's open API. More at https://datacircle.dev
if exists('g:loaded_datacircle') || !has('vim9script') || v:version < 900
  finish
endif
vim9script
g:loaded_datacircle = 1

import autoload 'datacircle.vim'

command -nargs=* -complete=customlist,datacircle#Complete Datacircle datacircle.Run(<q-args>)
