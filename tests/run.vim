vim9script
# The plugin's tests, as a user runs it: each :Datacircle command, its keys, completion, the functions, :help.
#   tests/standin.sh [vim]   on a stand-in API (tests/standin.py)
#   tests/live.sh [vim]      on Datacircle's API itself, some 20 calls
# Each runs vim -Nu tests/vimrc -i NONE -n -es -S tests/run.vim with DATACIRCLE_TEST_BASE (the stand-in's address, or live),
# DATACIRCLE_TEST_LOG (the stand-in's log) and DATACIRCLE_TEST_OUT (where the results go). Vim exits 1 on a failure.

const BASE = $DATACIRCLE_TEST_BASE
const LOG = $DATACIRCLE_TEST_LOG
const OUT = $DATACIRCLE_TEST_OUT
const LIVE = BASE ==# 'live'
const OPENED = tempname()
const ROOT = fnamemodify(expand('<sfile>'), ':p:h:h')

if !LIVE
  g:datacircle_base_url = BASE .. '/v1'
endif
# o opens its page through this, never a browser.
g:datacircle_browser = ['sh', '-c', 'printf "%s\n" "$1" >> "$0"', OPENED]

var passed = 0
var failed = 0
var report: list<string> = []

def Check(name: string, ok: bool, detail: any = null)
  if ok
    passed += 1
  else
    failed += 1
    report->add('FAIL ' .. name .. (type(detail) == v:t_none ? '' : ': ' .. string(detail)))
  endif
enddef

def Text(): string
  return join(getline(1, '$'), "\n")
enddef

def Has(name: string, needle: string)
  Check(name, stridx(Text(), needle) >= 0, {wanted: needle, got: Text()})
enddef

# Waits till the table of the current buffer is written.
def Settled()
  var waited = 0
  while (&filetype !=# 'datacircle' || getline(1) =~# '^Asking') && waited < 60000
    sleep 20m
    waited += 20
  endwhile
  Check('an answer within 60 s', waited < 60000, getline(1))
enddef

# The stand-in's log: the requests it took since the last read.
var seen = 0
def Requests(): list<any>
  if LIVE
    return []
  endif
  var lines = readfile(LOG)
  var out = slice(lines, seen)->map((_, line) => json_decode(line))
  seen = len(lines)
  return out
enddef

def Run(command: string)
  Requests()
  execute command
  Settled()
enddef

def Press(keys: string)
  Requests()
  execute 'normal ' .. keys
  Settled()
enddef

# The rows of a table: the lines between its header (line 3) and the blank line after them.
def Rows(): list<string>
  var rows: list<string> = []
  for line in getline(4, '$')
    if line == ''
      break
    endif
    rows->add(line)
  endfor
  return rows
enddef

def Opened(count: number): list<string>
  var waited = 0
  while (!filereadable(OPENED) || len(readfile(OPENED)) < count) && waited < 5000
    sleep 20m
    waited += 20
  endwhile
  return filereadable(OPENED) ? readfile(OPENED) : []
enddef

def Messages(): string
  return execute('messages')
enddef

def Waited(Call: func): list<any>
  var result: list<any> = []
  Call((answer, err) => {
    result = [answer, err]
  })
  var waited = 0
  while empty(result) && waited < 60000
    sleep 20m
    waited += 20
  endwhile
  return empty(result) ? [null, {message: 'no answer in 60 s'}] : result
enddef

def Query(request: any, key: string): string
  return type(request) == v:t_dict ? get(request.query, key, '') : ''
enddef

def Path(request: any): string
  return type(request) == v:t_dict ? request.path : ''
enddef

def StandIn()
  var r: list<any>
  # :Datacircle with no word: every API.
  Run('Datacircle')
  Check('buffer name', bufname() ==# 'datacircle://apis', bufname())
  Check('not modifiable', !&modifiable)
  Check('a scratch buffer', &buftype ==# 'nofile' && !&swapfile)
  Has('apis title', 'Every GTM API on Datacircle')
  Has('apis header', "API               SLUG                   PLANS  PROVIDERS  BEST PLAN                SCORE  PER 1,000\n")
  Has('apis row', "Employee email    email-finder           5469   361        GetProspect: Growth 50k  84.1   $7.98\n")
  Has('apis row with no best plan', "Company profile   linkedin-company-data  1200   90\n")
  Has('apis summary', "3 APIs\nFrom https://datacircle.dev")
  Check('apis rows', len(Rows()) == 3, Rows())
  r = Requests()
  Check('one call of /apis', len(r) == 1 && Path(get(r, 0, null)) ==# '/v1/apis', r)
  Check('gzip asked', len(r) > 0 && r[0].gzip =~# 'gzip', r)
  Check('its user agent', len(r) > 0 && r[0].agent =~# '^datacircle.vim/0.1.0', r)
  Check('cursor on the first row', line('.') == 4, line('.'))
  Check('highlights', !empty(prop_list(1)) && prop_list(1)[0].type ==# 'DatacircleTitle', prop_list(1))

  Run('Datacircle apis email')
  Check('apis matched', len(Rows()) == 2, Rows())
  Has('apis matched summary', '2 of 3 APIs')
  Has('apis matched title', 'GTM APIs whose name holds “email”')
  var wins = winnr('$')

  # <CR> on an API: who is best for it, in the same window.
  Press("\<CR>")
  Has('best from apis', 'Who is best for Employee email')
  Check('same window', winnr('$') == wins, winnr('$'))
  r = Requests()
  Check('best called with the default limit', len(r) == 1 && Path(r[0]) ==# '/v1/apis/email-finder/best' && Query(r[0], 'limit') ==# '10', r)

  Run('Datacircle best email-finder 2')
  r = Requests()
  Check("best's limit", Query(get(r, 0, null), 'limit') ==# '2', r)
  Check('best rows', len(Rows()) == 2, Rows())
  Has('best header', 'RANK  PROVIDER     PLAN        SCORE  PER 1,000  PRICE')
  Has('best row 1', '#1    GetProspect  Growth 50k  84.1   $7.98      $399.00/month')
  Has('best row 2', '#2    WizLeads     Cartel      78.2   $4.49      $449.00/3 months')
  Has('best summary', "Showing 2 of 5469 plans\nFrom https://datacircle.dev/best-email-finder-api")

  # o: the plan's page.
  cursor(4, 1)
  normal o
  Check("o opens the plan's page", get(Opened(1), -1, '') ==# 'https://datacircle.dev/find-email-apis/getprospect/growth-50k', Opened(1))
  cursor(1, 1)
  normal o
  Check("o off a row opens the table's page", get(Opened(2), -1, '') ==# 'https://datacircle.dev/best-email-finder-api', Opened(2))

  # <CR> on a plan: its provider, here one the stand-in doesn't know: the API's words.
  cursor(5, 1)
  Press("\<CR>")
  r = Requests()
  Check('provider from best', Path(get(r, 0, null)) ==# '/v1/providers/wizleads', r)
  Has("a 404's words", "no provider has the slug wizleads: find one by name at /v1/plans?query=<its name>, each plan's provider")

  Run('Datacircle best Employee email')
  r = Requests()
  Check('an API by its name: its slug', len(r) == 1 && Path(r[0]) ==# '/v1/apis/email-finder/best', r)
  Run('Datacircle best email finder 1')
  r = Requests()
  Check("an API's slug in words", Path(get(r, 0, null)) ==# '/v1/apis/email-finder/best' && Query(r[0], 'limit') ==# '1', r)

  Run('Datacircle best nope')
  Has('unknown API', 'no API has the slug nope')
  Check('not the list of slugs', stridx(Text(), 'linkedin-company-data') < 0)

  Run('Datacircle plans')
  r = Requests()
  Check('plans with the default limit and no sort', Query(get(r, 0, null), 'limit') ==# '10' && !has_key(r[0].query, 'sort'), r)
  Has('plans title', 'Plans · best first')
  Has('plans on request', 'Bright Data  Enterprise                          on request')
  Has('plans free in euros', 'Hunter       Free        #40   50.0   $0         free')
  Has('plans summary', "Showing 1 to 4 of 4 plans\nFrom https://datacircle.dev")

  Run('Datacircle plans api=email-finder sort=price limit=2')
  r = Requests()
  Check("plans' options", Query(get(r, 0, null), 'api') ==# 'email-finder' && Query(r[0], 'sort') ==# 'price' && Query(r[0], 'limit') ==# '2', r)
  Has("plans' title", 'Plans on Employee email · lowest price per 1,000 first')
  Has('plans page 1', "Showing 1 to 2 of 4 plans\nFrom https://datacircle.dev/best-email-finder-api")
  Press(']]')
  r = Requests()
  Check(']] asks the next plans', Query(get(r, 0, null), 'offset') ==# '2' && Query(r[0], 'limit') ==# '2' && Query(r[0], 'sort') ==# 'price', r)
  Has('plans page 2', 'Showing 3 to 4 of 4 plans')
  Press(']]')
  Check(']] at the end asks nothing', len(Requests()) == 0)
  Press('[[')
  r = Requests()
  Check('[[ asks the plans before', Query(get(r, 0, null), 'offset') ==# '0', r)
  Has('plans page 1 again', 'Showing 1 to 2 of 4 plans')

  Run('Datacircle plans hunter')
  r = Requests()
  Check("plans' words", Query(get(r, 0, null), 'query') ==# 'hunter', r)
  Has('plans matching', 'Plans matching “hunter” · best first')
  Run('Datacircle plans zzz')
  Has('no plan', 'No plan found')
  Run('Datacircle plans b&d =x')
  r = Requests()
  Check("plans' words encoded", Query(get(r, 0, null), 'query') ==# 'b&d =x', r)

  Run('Datacircle plans sort=bad')
  Has("a 400's words", 'sort must be one of: score, provider, price')

  messages clear
  Datacircle plans foo=1
  Check('an unknown option', Messages() =~# 'not foo=', Messages())
  Datacircle nope
  Check('an unknown command', Messages() =~# 'No command nope' && Messages() =~# ':Datacircle provider <provider>', Messages())
  Datacircle best
  Check('best with no API', Messages() =~# 'Which API?', Messages())
  Datacircle provider
  Check('provider with none', Messages() =~# 'Which provider?', Messages())
  messages clear

  Run('Datacircle provider Bright Data')
  r = Requests()
  Check('a provider by its name', Path(get(r, 0, null)) ==# '/v1/providers/bright-data' && empty(r[0].query), r)
  Has('provider title', 'Bright Data on 2 APIs (https://brightdata.com)')
  Has('provider row', 'Employee email   email-finder           #3    Scale       61.0   $1.30      $499.00/month')
  Has('provider yearly', 'Company profile  linkedin-company-data        Enterprise                    $1200.00/year')
  Has('provider summary', '3 plans on 2 APIs')
  cursor(6, 1)
  Press("\<CR>")
  r = Requests()
  Check("<CR> on a provider's API: who is best for it", Path(get(r, 0, null)) ==# '/v1/apis/linkedin-company-data/best', r)

  # A 429: waited for as its Retry-After says, once.
  var started = reltime()
  Run('Datacircle provider slow')
  r = Requests()
  Check('429 then the answer', len(r) == 2 && Path(r[1]) ==# '/v1/providers/slow', r)
  Check("waited Retry-After's second", reltimefloat(reltime(started)) >= 1.0, reltimestr(reltime(started)))
  Has('the answer after a 429', 'Bright Data on 2 APIs')
  Run('Datacircle provider busy')
  Check('a second 429 is said', len(Requests()) == 2)
  Has("a second 429's words", "Datacircle's API takes 60 calls a minute from one address: try again in 1 s")

  # R calls again.
  Run('Datacircle apis')
  Press('R')
  Check('R calls again', len(Requests()) == 1)

  # Completion.
  Check('complete commands', getcompletion('Datacircle ', 'cmdline') == ['apis', 'best', 'plans', 'provider'],
    getcompletion('Datacircle ', 'cmdline'))
  Check('complete an API', getcompletion('Datacircle best email-', 'cmdline') == ['email-finder', 'email-verification'],
    getcompletion('Datacircle best email-', 'cmdline'))
  Check("complete plans' options", getcompletion('Datacircle plans hunter ', 'cmdline') == ['api=', 'sort=', 'limit=', 'offset='],
    getcompletion('Datacircle plans hunter ', 'cmdline'))
  Check('complete sort=', getcompletion('Datacircle plans sort=p', 'cmdline') == ['sort=provider', 'sort=price'],
    getcompletion('Datacircle plans sort=p', 'cmdline'))
  Check('complete api=', getcompletion('Datacircle plans api=linked', 'cmdline') == ['api=linkedin-company-data'],
    getcompletion('Datacircle plans api=linked', 'cmdline'))

  # q closes the table's window.
  wins = winnr('$')
  normal q
  Check('q closes', winnr('$') == wins - 1, winnr('$'))

  # Where a table opens.
  g:datacircle_open = 'vsplit'
  Run('Datacircle apis')
  Check('vsplit', winlayout()[0] ==# 'row', winlayout())
  close
  g:datacircle_open = 'tab'
  var tabs = tabpagenr('$')
  Run('Datacircle apis')
  Check('tab', tabpagenr('$') == tabs + 1, tabpagenr('$'))
  tabclose
  g:datacircle_open = 'current'
  enew
  setline(1, 'changed')
  Run('Datacircle apis')
  Check('current on a changed buffer: a split', winnr('$') == 2 && &filetype ==# 'datacircle', winnr('$'))
  close
  bwipeout!
  unlet g:datacircle_open

  # The API down, and a 5xx.
  g:datacircle_base_url = 'http://127.0.0.1:9/v1'
  g:datacircle_timeout = 5
  Run('Datacircle apis')
  Has('the API down', "Could not reach Datacircle's API: ")
  g:datacircle_base_url = BASE
  g:datacircle_timeout = 30
  var [answer, err] = datacircle#Wait('/broken', {}, 10000)
  Check('a 5xx', type(answer) == v:t_none && get(err, 'message', '') ==# "Datacircle's API answered HTTP 500" && !has_key(err, 'status'), err)
  g:datacircle_base_url = BASE .. '/v1'
  Requests()
enddef

def Both()
  var [apis, err] = Waited((Done) => datacircle#Apis(Done))
  Check('datacircle#Apis()', empty(err) && len(apis) >= (LIVE ? 100 : 3), err)
  var best = Waited((Done) => datacircle#Best('email-finder', {limit: 2}, Done))[0]
  Check('datacircle#Best()', type(best) == v:t_dict && len(best.plans) == 2 && best.plans[0].rank == 1, best)
  var plans = Waited((Done) => datacircle#Plans({api: 'email-finder', query: 'hunter', sort: 'price', limit: 3}, Done))[0]
  Check('datacircle#Plans()', type(plans) == v:t_dict && plans.total >= 1 && tolower(plans.plans[0].provider) =~# 'hunter', plans)
  var provider = Waited((Done) => datacircle#Provider('Bright Data', Done))[0]
  Check('datacircle#Provider()', type(provider) == v:t_dict && provider.slug ==# 'bright-data', provider)
  var nope = Waited((Done) => datacircle#Best('nope', {}, Done))[1]
  Check('an error', get(nope, 'status', 0) == 404 && get(nope, 'message', '') ==# 'no API has the slug nope', nope)

  # The same from a legacy script, as a vimrc calls it.
  g:legacy = {}
  legacy call datacircle#Best('email-finder', {'limit': 1}, {answer, err -> extend(g:legacy, {'answer': answer, 'err': err})})
  var waited = 0
  while empty(g:legacy) && waited < 60000
    sleep 20m
    waited += 20
  endwhile
  Check('called from a legacy script', !empty(g:legacy) && empty(g:legacy.err) && len(g:legacy.answer.plans) == 1, g:legacy)

  # datacircle#Show() as a vimrc's mapping calls it.
  datacircle#Show('best', {api: 'email-finder', limit: 3})
  Settled()
  Check('datacircle#Show()', len(Rows()) == 3, Rows())
  close
enddef

def Live()
  Run('Datacircle apis')
  Check('live apis', len(Rows()) >= 100, len(Rows()))
  Has("live apis' page", 'From https://datacircle.dev')
  Run('Datacircle best email-finder 5')
  Check('live best', len(Rows()) == 5, Rows())
  Has("live best's page", 'From https://datacircle.dev/best-email-finder-api')
  Check("live best's first row", get(Rows(), 0, '') =~# '^#1 ', Rows())
  Press("\<CR>")
  Has('live <CR> to its provider', ' APIs (http')
  Run('Datacircle best Employee email 3')
  Has('live best by name', 'Who is best for Employee email')
  Run('Datacircle plans apollo sort=price limit=3')
  Has('live plans', 'Showing 1 to 3 of ')
  Press(']]')
  Has('live next plans', 'Showing 4 to 6 of ')
  Run('Datacircle provider bright-data')
  Has('live provider', 'Bright Data on ')
  Run('Datacircle best nope')
  Has('live 404', 'no API has the slug nope')
  var slugs = getcompletion('Datacircle best email-f', 'cmdline')
  Check('live completion', index(slugs, 'email-finder') >= 0, slugs)
enddef

def Help()
  execute 'helptags ' .. fnameescape(ROOT .. '/doc')
  for tag in [':Datacircle', 'datacircle-functions', 'g:datacircle_open', 'datacircle-keys']
    try
      execute 'help ' .. tag
      Check(':help ' .. tag, &filetype ==# 'help' && getline('.') =~# '\V*' .. escape(tag, '\\') .. '*', [&filetype, getline('.')])
      helpclose
    catch
      Check(':help ' .. tag, false, v:exception)
    endtry
  endfor
enddef

def Main()
  try
    if !LIVE
      StandIn()
    endif
    Both()
    if LIVE
      Live()
    endif
    Help()
  catch
    Check('no exception', false, v:exception .. ' at ' .. v:throwpoint)
  endtry
  # An error in a job's or a timer's callback shows only in :messages.
  Check('no error message', Messages() !~# 'E\d\+:', Messages())
  report->add(printf('%s, Vim %d.%d.%04d: %d passed, %d failed', LIVE ? 'live' : 'stand-in', v:version / 100, v:version % 100,
    v:versionlong % 10000, passed, failed))
  writefile(report, OUT)
  execute failed == 0 ? 'qall!' : 'cquit!'
enddef

Main()
