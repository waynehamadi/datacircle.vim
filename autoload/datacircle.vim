vim9script
# datacircle.vim: find the best GTM APIs from Vim, with Datacircle's open API (https://api.datacircle.dev/v1). No key, no sign-up.
# More at https://datacircle.dev
# Each call runs curl as a job, so Vim never waits on it.

import autoload 'datacircle/view.vim'

export const VERSION = '0.1.0'

const SUBCOMMANDS = ['apis', 'best', 'plans', 'provider']
const PLAN_KEYS = ['api', 'sort', 'limit', 'offset']
const SORTS = ['score', 'provider', 'price']

const USAGE =<< trim END
  :Datacircle apis [words]                 every GTM API, with its best plan
  :Datacircle best <api> [limit]           who is best for an API
  :Datacircle plans [words] [api=<api>] [sort=score|provider|price] [limit=<n>] [offset=<n>]
  :Datacircle provider <provider>          one provider's rank and plans on each API
END

# The settings, read at each call.
export def Config(): dict<any>
  return {
    base_url: get(g:, 'datacircle_base_url', 'https://api.datacircle.dev/v1'),
    timeout: get(g:, 'datacircle_timeout', 30),
    limit: get(g:, 'datacircle_limit', 10),
    open: get(g:, 'datacircle_open', 'split'),
  }
enddef

def Text(value: any): string
  if type(value) == v:t_none
    return ''
  endif
  return type(value) == v:t_string ? value : string(value)
enddef

def Later(Done: func, err: dict<any>)
  timer_start(0, (_) => Done(null, err))
enddef

# Retry-After from the headers curl wrote, in seconds: 0 when there is none.
def RetryAfter(file: string): number
  if !filereadable(file)
    return 0
  endif
  for line in readfile(file)
    var value = matchstr(line, '\c^retry-after:\s*\zs\d\+')
    if value != ''
      return str2nr(value)
    endif
  endfor
  return 0
enddef

def Clean(files: dict<string>)
  for file in values(files)
    delete(file)
  endfor
enddef

# Calls one path and gives its JSON to Done(answer, {}), or Done(null, err): err.status is the API's 4xx and err.message its own
# words; a call that failed (no answer, a 5xx) has no status. A 429 is waited for once, as its Retry-After says.
export def Get(path: string, query: dict<any>, Done: func, attempt: number = 0)
  if !executable('curl')
    Later(Done, {message: 'datacircle.vim needs curl, and none is on your PATH'})
    return
  endif
  var config = Config()
  var files = {body: tempname(), headers: tempname(), errors: tempname()}
  var command = ['curl', '-sS', '--compressed', '--max-time', Text(config.timeout),
    '-H', 'Accept: application/json',
    '-A', 'datacircle.vim/' .. VERSION .. ' (+https://github.com/waynehamadi/datacircle.vim)',
    '-D', files.headers, '-w', '\n%{http_code}', '-G']
  for key in sort(keys(query))
    var value = Text(query[key])
    if value != ''
      command += ['--data-urlencode', key .. '=' .. value]
    endif
  endfor
  command->add(substitute(Text(config.base_url), '/\+$', '', '') .. path)
  var job = job_start(command, {
    in_io: 'null',
    out_io: 'file', out_name: files.body,
    err_io: 'file', err_name: files.errors,
    exit_cb: (_, code) => Finish(code, files, path, query, Done, attempt),
  })
  if job_status(job) ==# 'fail'
    Clean(files)
    Later(Done, {message: 'datacircle.vim could not start curl'})
  endif
enddef

def Finish(code: number, files: dict<string>, path: string, query: dict<any>, Done: func, attempt: number)
  var lines = filereadable(files.body) ? readfile(files.body, 'b') : []
  var why = filereadable(files.errors) ? trim(join(readfile(files.errors), ' ')) : ''
  var wait = RetryAfter(files.headers)
  Clean(files)
  var status = empty(lines) ? 0 : str2nr(lines[-1])
  if code != 0 || status == 0
    Done(null, {message: "Could not reach Datacircle's API: " .. (why != '' ? why : 'curl exited ' .. code)})
    return
  endif
  if status == 429
    if wait < 1 || wait > 60
      wait = 60
    endif
    if attempt == 0
      timer_start(wait * 1000, (_) => Get(path, query, Done, 1))
      return
    endif
    Done(null, {status: 429, message: printf("Datacircle's API takes 60 calls a minute from one address: try again in %d s", wait)})
    return
  endif
  var body = join(slice(lines, 0, -1), "\n")
  var answer: any = null
  var decoded = false
  if body =~ '\S'
    try
      answer = json_decode(body)
      decoded = true
    catch
    endtry
  endif
  if status >= 400 && status < 500
    var words = decoded && type(answer) == v:t_dict ? Text(get(answer, 'error', '')) : ''
    Done(null, {status: status, message: words != '' ? words : "Datacircle's API answered HTTP " .. status})
    return
  endif
  if status >= 300 || !decoded
    Done(null, {message: "Datacircle's API answered HTTP " .. status})
    return
  endif
  Done(answer, {})
enddef

# The same call, waited for (completion only, never a command): [answer, err].
export def Wait(path: string, query: dict<any>, ms: number = 10000): list<any>
  var result: list<any> = []
  Get(path, query, (answer, err) => {
    result = [answer, err]
  })
  var waited = 0
  while empty(result) && waited < ms
    sleep 20m
    waited += 20
  endwhile
  return empty(result) ? [null, {message: printf("Datacircle's API did not answer in %d s", ms / 1000)}] : result
enddef

# The API's rule for a provider's slug: its name in lowercase letters and digits, the rest a hyphen.
export def Slugify(name: any): string
  var slug = substitute(tolower(trim(Text(name))), '[^a-z0-9]\+', '-', 'g')
  return substitute(slug, '^-\+\|-\+$', '', 'g')
enddef

def LimitOf(value: any): any
  var text = trim(Text(value))
  if text !~ '^-\?\d\+$'
    return null
  endif
  return max([1, min([50, str2nr(text)])])
enddef

# /apis is small and changes once a day at most: kept an hour, for completion and for an API given by its name.
var kept_at = 0
var kept_apis: list<any> = []

def Keep(apis: any)
  if type(apis) == v:t_list
    kept_at = localtime()
    kept_apis = apis
  endif
enddef

# Every API on Datacircle, with its slug, its plans and providers and its best plan: GET /apis.
export def Apis(Done: func)
  Get('/apis', {}, (apis, err) => {
    if empty(err)
      Keep(apis)
    endif
    Done(apis, err)
  })
enddef

# The APIs kept from the last hour, or [] when there are none.
export def KeptApis(): list<any>
  return localtime() - kept_at < 3600 ? kept_apis : []
enddef

# The slugs of every API, waited for once (for completion).
export def Slugs(): list<string>
  var apis = KeptApis()
  if empty(apis)
    var result = Wait('/apis', {}, 5000)
    Keep(result[0])
    apis = KeptApis()
  endif
  var slugs: list<string> = []
  for api in apis
    if type(api) == v:t_dict
      slugs->add(Text(get(api, 'slug', '')))
    endif
  endfor
  return slugs
enddef

def FindApi(apis: any, name: string): string
  for item in type(apis) == v:t_list ? apis : []
    if type(item) == v:t_dict && (tolower(Text(get(item, 'api', ''))) ==# tolower(name) || Text(get(item, 'slug', '')) ==# Slugify(name))
      return Text(item.slug)
    endif
  endfor
  return Slugify(name)
enddef

# An API given by its slug, its name ("Employee email") or its slug in other words: its slug.
def ApiSlug(api: string, Done: func)
  var name = trim(api)
  if name =~# '^[a-z0-9-]\+$'
    Done(name)
    return
  endif
  var apis = KeptApis()
  if !empty(apis)
    Done(FindApi(apis, name))
    return
  endif
  Apis((answer, _) => Done(FindApi(answer, name)))
enddef

# Who is best for an API, best first: GET /apis/{slug}/best. api is its slug as Apis() gives it (email-finder) or its name
# (Employee email); opts.limit how many plans, 1 to 50.
export def Best(api: string, opts: dict<any>, Done: func)
  ApiSlug(api, (slug) => {
    if slug == ''
      Done(null, {message: 'Which API? Give its slug, as email-finder'})
      return
    endif
    Get('/apis/' .. slug .. '/best', {limit: LimitOf(get(opts, 'limit', null))}, Done)
  })
enddef

# Searches the plans: GET /plans. opts: api, query, sort (score, provider or price), limit and offset.
export def Plans(opts: dict<any>, Done: func)
  var offset = trim(Text(get(opts, 'offset', null)))
  Get('/plans', {
    api: get(opts, 'api', null),
    query: get(opts, 'query', null),
    sort: get(opts, 'sort', null),
    limit: LimitOf(get(opts, 'limit', null)),
    offset: offset =~ '^-\?\d\+$' ? max([0, str2nr(offset)]) : null,
  }, Done)
enddef

# One provider on every API it is on, its rank and plans on each: GET /providers/{slug}. provider is its slug (bright-data)
# or its name (Bright Data).
export def Provider(provider: string, Done: func)
  var slug = Slugify(provider)
  if slug == ''
    Later(Done, {message: 'Which provider? Give its name or slug, as bright-data'})
    return
  endif
  Get('/providers/' .. slug, {}, Done)
enddef

# Shows a table in a buffer of its own, as :Datacircle does. kind: apis, best, plans or provider; args: words (apis), api and
# limit (best), the plans' options (plans), provider (provider).
export def Show(kind: string, args: dict<any> = {})
  view.Show(kind, args)
enddef

def Fail(message: string)
  echohl ErrorMsg
  for line in split(message, "\n")
    echomsg line
  endfor
  echohl None
enddef

# :Datacircle's words: its command, then its words and its key=value options apart.
export def Run(line: string)
  var fargs = split(line)
  var sub = empty(fargs) ? 'apis' : remove(fargs, 0)
  var words: list<string> = []
  var options: dict<string> = {}
  for arg in fargs
    var parts = matchlist(arg, '^\(\a\+\)=\(.*\)$')
    if empty(parts)
      words->add(arg)
    else
      options[tolower(parts[1])] = parts[2]
    endif
  endfor
  if sub ==# 'apis'
    Show('apis', {words: join(words)})
  elseif sub ==# 'best'
    var limit = get(options, 'limit', '')
    if limit == '' && len(words) > 1 && words[-1] =~ '^\d\+$'
      limit = remove(words, -1)
    endif
    if empty(words)
      Fail('Which API? :Datacircle best <api>, as :Datacircle best email-finder')
      return
    endif
    Show('best', {api: join(words), limit: limit})
  elseif sub ==# 'plans'
    for key in keys(options)
      if index(PLAN_KEYS, key) < 0 && key !=# 'query'
        Fail(printf('plans takes api=, sort=, limit= and offset=, not %s=', key))
        return
      endif
    endfor
    Show('plans', {
      query: empty(words) ? get(options, 'query', '') : join(words),
      api: get(options, 'api', ''),
      sort: get(options, 'sort', ''),
      limit: get(options, 'limit', ''),
      offset: get(options, 'offset', ''),
    })
  elseif sub ==# 'provider'
    if empty(words)
      Fail('Which provider? :Datacircle provider <provider>, as :Datacircle provider bright-data')
      return
    endif
    Show('provider', {provider: join(words)})
  else
    Fail(printf("No command %s. Use:\n%s", sub, join(USAGE, "\n")))
  endif
enddef

def Starting(items: list<string>, lead: string): list<string>
  return copy(items)->filter((_, item) => stridx(item, lead) == 0)
enddef

# :Datacircle's completion: its commands, the APIs and the options of plans.
export def Complete(lead: string, line: string, pos: number): list<string>
  var args = split(substitute(strpart(line, 0, pos), '^\s*\S\+\s*', '', ''), '\s\+', true)
  if len(args) <= 1
    return Starting(SUBCOMMANDS, lead)
  endif
  var sub = args[0]
  if sub ==# 'best' && len(args) == 2
    return Starting(Slugs(), lead)
  endif
  if sub ==# 'plans'
    var parts = matchlist(lead, '^\(\a\+\)=\(.*\)$')
    if !empty(parts) && parts[1] ==# 'api'
      return Starting(Slugs(), parts[2])->map((_, slug) => 'api=' .. slug)
    elseif !empty(parts) && parts[1] ==# 'sort'
      return Starting(SORTS, parts[2])->map((_, sort) => 'sort=' .. sort)
    endif
    return Starting(copy(PLAN_KEYS)->map((_, key) => key .. '='), lead)
  endif
  return []
enddef
