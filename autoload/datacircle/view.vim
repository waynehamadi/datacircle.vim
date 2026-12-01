vim9script
# The tables :Datacircle shows: one buffer a call, its page on datacircle.dev under it.

import autoload 'datacircle.vim'

const GROUPS = {
  DatacircleTitle: 'Title',
  DatacircleHeader: 'Statement',
  DatacircleSlug: 'Identifier',
  DatacircleScore: 'Number',
  DatacircleLink: 'Underlined',
  DatacircleMuted: 'Comment',
  DatacircleError: 'ErrorMsg',
}

def Highlights()
  for [name, link] in items(GROUPS)
    execute 'highlight default link ' .. name .. ' ' .. link
  endfor
enddef

Highlights()
for name in keys(GROUPS)
  if empty(prop_type_get(name))
    prop_type_add(name, {highlight: name})
  endif
endfor
augroup datacircle_highlights
  autocmd!
  autocmd ColorScheme * Highlights()
augroup END

# What each buffer shows and where each of its rows leads, by buffer; each call's buffer, by its name; the last call of each.
var shown: dict<any> = {}
var buffers: dict<number> = {}
var asked: dict<number> = {}
var calls = 0

def Text(value: any): string
  if type(value) == v:t_none
    return ''
  endif
  return type(value) == v:t_string ? value : string(value)
enddef

def Num(value: any): bool
  return type(value) == v:t_number || type(value) == v:t_float
enddef

def Whole(value: any): number
  return type(value) == v:t_float ? float2nr(value) : type(value) == v:t_number ? value : 0
enddef

def Field(value: any, key: string): any
  return type(value) == v:t_dict ? get(value, key, null) : null
enddef

def List(value: any): list<any>
  return type(value) == v:t_list ? value : []
enddef

def Rank(value: any): string
  return Num(value) ? '#' .. Whole(value) : ''
enddef

def Score(value: any): string
  return Num(value) ? printf('%.1f', value) : ''
enddef

def Money(value: any): string
  if !Num(value)
    return ''
  endif
  if value == 0
    return '$0'
  endif
  return printf(value < 0.01 ? '$%.4f' : '$%.2f', value)
enddef

const SIGNS = {USD: '$', EUR: "€", GBP: "£"}

def Amount(value: any, currency: string): string
  var money = currency == '' ? 'USD' : currency
  var sign = get(SIGNS, money, '')
  var number = printf('%.2f', value)
  return sign != '' ? sign .. number : number .. ' ' .. money
enddef

# A plan's price as the sheet on datacircle.dev writes it: "$39.00/month", "€99.00/year", "$468.00/15 months".
def Price(plan: any): string
  var billing = Text(Field(plan, 'billing'))
  var pay = Field(plan, 'pay')
  var months = Field(plan, 'termMonths')
  if billing ==# 'contact'
    return 'on request'
  elseif billing ==# 'free'
    return 'free'
  elseif billing ==# 'on-demand'
    return 'pay as you go'
  endif
  if !Num(pay)
    return billing ==# 'one-time' ? 'pay first' : ''
  endif
  var amount = Amount(pay, Text(Field(plan, 'currency')))
  if billing ==# 'one-time'
    return amount .. ' pay first'
  elseif Num(months) && months == 1
    return amount .. '/month'
  elseif Num(months) && months == 12
    return amount .. '/year'
  elseif Num(months) && months > 1
    return printf('%s/%d months', amount, Whole(months))
  endif
  return amount
enddef

def PlanName(provider: string, plan: string): string
  return plan == '' ? provider : provider .. ': ' .. plan
enddef

# The buffer of one call, made once and found again by its name.
def Buffer(name: string): number
  var buf = get(buffers, name, -1)
  if buf == -1 || !bufexists(buf)
    buf = bufadd(name)
    buffers[name] = buf
  endif
  setbufvar(buf, '&buftype', 'nofile')
  setbufvar(buf, '&bufhidden', 'hide')
  setbufvar(buf, '&swapfile', 0)
  bufload(buf)
  if getbufvar(buf, '&filetype') !=# 'datacircle'
    setbufvar(buf, '&filetype', 'datacircle')
  endif
  return buf
enddef

# A window of ours in this tab, or a new one where g:datacircle_open opens tables.
def Window(buf: number): number
  for win in gettabinfo(tabpagenr())[0].windows
    if getbufvar(winbufnr(win), '&filetype') ==# 'datacircle'
      win_gotoid(win)
      execute 'keepalt buffer ' .. buf
      return win
    endif
  endfor
  var open = Text(datacircle.Config().open)
  if open ==# 'vsplit'
    botright vsplit
  elseif open ==# 'tab'
    tab split
  elseif open !=# 'current'
    botright split
  endif
  try
    execute 'keepalt buffer ' .. buf
  catch
    # The current buffer has changes that 'hidden' won't keep: a split instead.
    botright split
    execute 'keepalt buffer ' .. buf
  endtry
  return win_getid()
enddef

# Writes lines into the buffer, each a list of [text, highlight] parts.
def Write(buf: number, parts: list<any>)
  var lines: list<string> = []
  var marks: list<list<any>> = []
  for line in parts
    var text = ''
    for part in line
      if len(part) > 1 && part[1] != '' && part[0] != ''
        marks->add([len(lines) + 1, len(text) + 1, len(part[0]), part[1]])
      endif
      text ..= part[0]
    endfor
    # A row whose last cells are empty ends on the last cell it has.
    lines->add(substitute(text, '\s\+$', '', ''))
  endfor
  setbufvar(buf, '&modifiable', 1)
  setbufline(buf, 1, lines)
  var count = getbufinfo(buf)[0].linecount
  if count > len(lines)
    deletebufline(buf, len(lines) + 1, count)
  endif
  setbufvar(buf, '&modifiable', 0)
  setbufvar(buf, '&modified', 0)
  for [lnum, col, length, group] in marks
    var room = len(lines[lnum - 1]) - col + 1
    if room > 0
      prop_add(lnum, col, {bufnr: buf, length: min([length, room]), type: group})
    endif
  endfor
enddef

def Line(cells: list<any>, widths: list<number>, groups: list<any>): list<any>
  var parts: list<any> = []
  for i in range(len(cells))
    parts->add([cells[i], Text(get(groups, i, ''))])
    if i < len(cells) - 1
      parts->add([repeat(' ', widths[i] - strdisplaywidth(cells[i]) + 2)])
    endif
  endfor
  return parts
enddef

# A table's lines: its header, then a row a line, each column as wide as its widest cell, two spaces between.
def Columns(header: list<any>, rows: list<any>, groups: list<any>): list<any>
  var widths: list<number> = []
  for cell in header
    widths->add(strdisplaywidth(cell))
  endfor
  for row in rows
    for i in range(len(row))
      widths[i] = max([widths[i], strdisplaywidth(row[i])])
    endfor
  endfor
  var lines = [Line(header, widths, repeat(['DatacircleHeader'], len(header)))]
  for row in rows
    lines->add(Line(row, widths, groups))
  endfor
  return lines
enddef

def Contains(text: string, words: list<string>): bool
  for word in words
    if stridx(text, word) < 0
      return false
    endif
  endfor
  return true
enddef

def RenderApis(answer: any, args: dict<any>): dict<any>
  var apis = List(answer)
  var asked_words = trim(Text(get(args, 'words', '')))
  var words = split(tolower(asked_words))
  var rows: list<any> = []
  var leads: list<any> = []
  for api in apis
    var name = Text(Field(api, 'api'))
    var slug = Text(Field(api, 'slug'))
    if Contains(tolower(name .. ' ' .. slug), words)
      var best = Field(api, 'best')
      rows->add([name, slug, Text(Field(api, 'plans')), Text(Field(api, 'providers')),
        PlanName(Text(Field(best, 'provider')), Text(Field(best, 'plan'))), Score(Field(best, 'score')),
        Money(Field(best, 'perThousand'))])
      leads->add({kind: 'best', args: {api: slug}, page: Text(Field(api, 'bestPage'))})
    endif
  endfor
  return {
    title: empty(words) ? 'Every GTM API on Datacircle' : printf("GTM APIs whose name holds “%s”", asked_words),
    header: ['API', 'SLUG', 'PLANS', 'PROVIDERS', 'BEST PLAN', 'SCORE', 'PER 1,000'],
    groups: ['', 'DatacircleSlug', '', '', '', 'DatacircleScore'],
    rows: rows, leads: leads,
    summary: empty(words) ? printf('%d APIs', len(apis)) : printf('%d of %d APIs', len(rows), len(apis)),
    page: 'https://datacircle.dev',
    keys: "<CR> who is best for the API · o its page on datacircle.dev · q close",
  }
enddef

def RenderBest(answer: any, args: dict<any>): dict<any>
  var rows: list<any> = []
  var leads: list<any> = []
  for plan in List(Field(answer, 'plans'))
    var provider = Text(Field(plan, 'provider'))
    rows->add([Rank(Field(plan, 'rank')), provider, Text(Field(plan, 'plan')), Score(Field(plan, 'score')),
      Money(Field(plan, 'perThousand')), Price(plan)])
    leads->add({kind: 'provider', args: {provider: provider}, page: Text(Field(plan, 'page'))})
  endfor
  var api = Text(Field(answer, 'api'))
  var total = Field(answer, 'total')
  var page = Text(Field(answer, 'bestPage'))
  return {
    title: 'Who is best for ' .. (api != '' ? api : Text(get(args, 'api', ''))),
    header: ['RANK', 'PROVIDER', 'PLAN', 'SCORE', 'PER 1,000', 'PRICE'],
    groups: ['DatacircleScore', '', '', 'DatacircleScore'],
    rows: rows, leads: leads,
    summary: printf('Showing %d of %d plans', len(rows), Num(total) ? Whole(total) : len(rows)),
    page: page != '' ? page : 'https://datacircle.dev',
    keys: "<CR> the provider on every API · o the plan's page · q close",
  }
enddef

const SORT_WORDS = {score: 'best first', provider: 'A to Z', price: 'lowest price per 1,000 first'}

def RenderPlans(answer: any, args: dict<any>): dict<any>
  var plans = List(Field(answer, 'plans'))
  var rows: list<any> = []
  var leads: list<any> = []
  for plan in plans
    var provider = Text(Field(plan, 'provider'))
    rows->add([Text(Field(plan, 'api')), provider, Text(Field(plan, 'plan')), Rank(Field(plan, 'rank')), Score(Field(plan, 'score')),
      Money(Field(plan, 'perThousand')), Price(plan)])
    leads->add({kind: 'provider', args: {provider: provider}, page: Text(Field(plan, 'page'))})
  endfor
  var query = Text(get(args, 'query', ''))
  var api = Text(get(args, 'api', ''))
  var sort = Text(get(args, 'sort', ''))
  var title = ['Plans']
  if query != ''
    title->add(printf("matching “%s”", query))
  endif
  if api != ''
    var name = Text(Field(get(plans, 0, null), 'api'))
    title->add('on ' .. (name != '' ? name : api))
  endif
  title->add("· " .. get(SORT_WORDS, sort == '' ? 'score' : sort, sort))
  var offset = Whole(Field(answer, 'offset'))
  var total = Num(Field(answer, 'total')) ? Whole(Field(answer, 'total')) : len(rows)
  var limit = Text(get(args, 'limit', '')) =~ '^\d\+$' ? str2nr(args.limit) : Whole(datacircle.Config().limit)
  var summary = printf('Showing %d to %d of %d plans', offset + 1, offset + len(rows), total)
  if empty(rows)
    summary = total == 0 ? 'No plan found' : printf('No plan after the first %d of %d', offset, total)
  endif
  var page = Text(Field(answer, 'bestPage'))
  if page == ''
    page = Text(Field(answer, 'sheetPage'))
  endif
  return {
    title: join(title),
    header: ['API', 'PROVIDER', 'PLAN', 'RANK', 'SCORE', 'PER 1,000', 'PRICE'],
    groups: ['', '', '', 'DatacircleScore', 'DatacircleScore'],
    rows: rows, leads: leads,
    summary: summary,
    page: page != '' ? page : 'https://datacircle.dev',
    keys: "<CR> the provider on every API · o the plan's page · ]] next plans · [[ plans before · q close",
    more: offset + len(rows) < total ? {offset: offset + len(rows)} : {},
    less: offset > 0 ? {offset: max([0, offset - max([1, limit])])} : {},
  }
enddef

def RenderProvider(answer: any, args: dict<any>): dict<any>
  var apis = List(Field(answer, 'apis'))
  var rows: list<any> = []
  var leads: list<any> = []
  for api in apis
    var slug = Text(Field(api, 'slug'))
    for plan in List(Field(api, 'plans'))
      rows->add([Text(Field(api, 'api')), slug, Rank(Field(api, 'rank')), Text(Field(plan, 'plan')), Score(Field(plan, 'score')),
        Money(Field(plan, 'perThousand')), Price(plan)])
      var page = Text(Field(plan, 'page'))
      leads->add({kind: 'best', args: {api: slug}, page: page != '' ? page : Text(Field(api, 'bestPage'))})
    endfor
  endfor
  var website = Text(Field(answer, 'website'))
  return {
    title: printf('%s on %d APIs', Text(Field(answer, 'provider')), len(apis)) .. (website != '' ? ' (' .. website .. ')' : ''),
    header: ['API', 'SLUG', 'RANK', 'PLAN', 'SCORE', 'PER 1,000', 'PRICE'],
    groups: ['', 'DatacircleSlug', 'DatacircleScore', '', 'DatacircleScore'],
    rows: rows, leads: leads,
    summary: printf('%d plans on %d APIs', len(rows), len(apis)),
    page: 'https://datacircle.dev',
    keys: "<CR> who is best for that API · o the plan's page · q close",
  }
enddef

def Render(kind: string, answer: any, args: dict<any>): dict<any>
  if kind ==# 'apis'
    return RenderApis(answer, args)
  elseif kind ==# 'best'
    return RenderBest(answer, args)
  elseif kind ==# 'plans'
    return RenderPlans(answer, args)
  endif
  return RenderProvider(answer, args)
enddef

# Each kind's call, its arguments as :Datacircle and datacircle#Show() take them.
def Call(kind: string, args: dict<any>, Done: func)
  var limit = Text(get(args, 'limit', '')) != '' ? args.limit : datacircle.Config().limit
  if kind ==# 'apis'
    datacircle.Apis(Done)
  elseif kind ==# 'best'
    datacircle.Best(Text(get(args, 'api', '')), {limit: limit}, Done)
  elseif kind ==# 'plans'
    datacircle.Plans({api: get(args, 'api', null), query: get(args, 'query', null), sort: get(args, 'sort', null), limit: limit,
      offset: get(args, 'offset', null)}, Done)
  elseif kind ==# 'provider'
    datacircle.Provider(Text(get(args, 'provider', '')), Done)
  else
    timer_start(0, (_) => Done(null, {message: 'No such table: ' .. kind}))
  endif
enddef

def NameOf(kind: string, args: dict<any>): string
  var bits = ['datacircle://' .. kind]
  for key in ['words', 'api', 'provider', 'query', 'sort', 'limit', 'offset']
    var value = Text(get(args, key, ''))
    if value != ''
      bits->add(key .. '=' .. value)
    endif
  endfor
  return join(bits, '/')
enddef

def State(): dict<any>
  return get(shown, bufnr(), {})
enddef

def Lead(): dict<any>
  return get(get(State(), 'leads', {}), string(line('.')), {})
enddef

def Enter()
  var row = Lead()
  if !empty(row)
    Show(row.kind, row.args)
  endif
enddef

# A page in the browser: g:datacircle_browser's command when it is set, else the system's own.
def Open(url: string)
  var browser = get(g:, 'datacircle_browser', '')
  var command: list<any> = []
  if type(browser) == v:t_list && !empty(browser)
    command = browser + [url]
  elseif type(browser) == v:t_string && browser != ''
    command = [browser, url]
  elseif has('win32')
    command = ['rundll32', 'url.dll,FileProtocolHandler', url]
  elseif has('mac') || has('macunix')
    command = ['open', url]
  elseif executable('wslview')
    command = ['wslview', url]
  elseif executable('xdg-open')
    command = ['xdg-open', url]
  else
    echomsg url
    return
  endif
  job_start(command, {in_io: 'null', out_io: 'null', err_io: 'null', stoponexit: ''})
enddef

def OpenRow()
  var page = Text(get(Lead(), 'page', ''))
  if page == ''
    page = Text(get(State(), 'page', ''))
  endif
  if page != ''
    Open(page)
  endif
enddef

def Page(which: string)
  var state = State()
  if !empty(get(state, which, {}))
    Show(state.kind, extendnew(state.args, state[which]))
  endif
enddef

def Again()
  var state = State()
  if !empty(state)
    Show(state.kind, state.args)
  endif
enddef

def Close()
  execute winnr('$') > 1 ? 'close' : 'bdelete'
enddef

def Keymaps()
  nnoremap <buffer> <nowait> <silent> <CR> <ScriptCmd>Enter()<CR>
  nnoremap <buffer> <nowait> <silent> o <ScriptCmd>OpenRow()<CR>
  nnoremap <buffer> <nowait> <silent> ]] <ScriptCmd>Page('more')<CR>
  nnoremap <buffer> <nowait> <silent> [[ <ScriptCmd>Page('less')<CR>
  nnoremap <buffer> <nowait> <silent> R <ScriptCmd>Again()<CR>
  nnoremap <buffer> <nowait> <silent> q <ScriptCmd>Close()<CR>
enddef

def Shown(buf: number, ask: number, kind: string, args: dict<any>, answer: any, err: dict<any>)
  if !bufloaded(buf) || get(asked, buf, 0) != ask
    return
  endif
  if !empty(err)
    shown[buf] = {kind: kind, args: args, leads: {}, page: ''}
    Write(buf, [[[Text(get(err, 'message', '')), 'DatacircleError']], [], [["R call again · q close", 'DatacircleMuted']]])
    return
  endif
  var view = Render(kind, answer, args)
  var lines: list<any> = [[[view.title, 'DatacircleTitle']], []]
  var leads: dict<any> = {}
  if !empty(view.rows)
    var table = Columns(view.header, view.rows, view.groups)
    for i in range(len(table))
      lines->add(table[i])
      if i > 0
        leads[string(len(lines))] = view.leads[i - 1]
      endif
    endfor
    lines->add([])
  endif
  lines += [[[view.summary]], [['From '], [view.page, 'DatacircleLink']], [], [[view.keys, 'DatacircleMuted']]]
  shown[buf] = {kind: kind, args: args, leads: leads, page: view.page, more: get(view, 'more', {}), less: get(view, 'less', {})}
  Write(buf, lines)
  for win in win_findbuf(buf)
    win_execute(win, 'normal! ' .. (empty(view.rows) ? 1 : 4) .. 'G0')
  endfor
enddef

# Calls the API and shows its answer as a table in a buffer of its own.
export def Show(kind: string, args: dict<any>)
  var buf = Buffer(NameOf(kind, args))
  var win = Window(buf)
  setwinvar(win, '&wrap', 0)
  setwinvar(win, '&cursorline', 1)
  Keymaps()
  calls += 1
  var ask = calls
  asked[buf] = ask
  Write(buf, [[["Asking Datacircle's API…", 'DatacircleMuted']]])
  Call(kind, args, (answer, err) => Shown(buf, ask, kind, args, answer, err))
enddef
