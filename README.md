# datacircle.vim

Find the best GTM APIs from Vim. This plugin lists every GTM API and the best providers for each one. The plugin also searches every plan. The data comes from [Datacircle](https://datacircle.dev)'s open API. No key, no sign-up.

```
:Datacircle best email-finder 5

Who is best for Employee email

RANK  PROVIDER     PLAN        SCORE  PER 1,000  PRICE
#1    GetProspect  Growth 50k  84.1   $7.98      $399.00/month
#2    GetProspect  Growth 20k  82.2   $9.95      $199.00/month
#3    WizLeads     Kingpin     78.2   $4.99      $499.00/month
#4    WizLeads     Cartel      78.2   $4.49      $449.00/3 months
#5    DataForB2B   Growth      78.1   $0.10      $499.00/month

Showing 5 of 5469 plans
From https://datacircle.dev/best-email-finder-api
```

## Install

With [vim-plug](https://github.com/junegunn/vim-plug):

```vim
Plug 'waynehamadi/datacircle.vim'
```

Or with Vim's built-in packages:

```sh
git clone https://github.com/waynehamadi/datacircle.vim ~/.vim/pack/datacircle/start/datacircle.vim
vim -u NONE -c 'helptags ~/.vim/pack/datacircle/start/datacircle.vim/doc' -c q
```

Other plugin managers install from the same repo: waynehamadi/datacircle.vim. You need Vim 9.0 or later and `curl`. For Neovim, use [datacircle.nvim](https://github.com/waynehamadi/datacircle.nvim).

## Use

```vim
:Datacircle apis                                 " every API, with its best plan
:Datacircle best email-finder                    " who is best for an API
:Datacircle best Employee email 20               " the same API by its name, 20 plans
:Datacircle plans api=email-finder sort=price    " an API's plans, lowest price per 1,000 first
:Datacircle plans apollo                         " plans whose provider or plan name holds "apollo"
:Datacircle provider bright-data                 " one provider's rank and plans on each API
```

`<Tab>` completes the commands, the APIs and the options of `plans`.

Each table opens in a new window. Keys in that window:

| Key | What the key does |
|---|---|
| `<CR>` | On an API, shows who is best for the API. On a plan, shows the plan's provider on every API |
| `o` | Opens the row's page on datacircle.dev in your browser |
| `]]` and `[[` | Show the next page of plans or the page before (`plans` only) |
| `R` | Loads the table again from the API |
| `q` | Closes the table |

## Settings

The plugin works with no setting. To change a default, add one of these lines to your vimrc:

```vim
let g:datacircle_open = 'split'      " where a table opens: 'split', 'vsplit', 'tab' or 'current'
let g:datacircle_limit = 10          " plans a table shows when you give no limit
let g:datacircle_timeout = 30        " seconds a call may take
let g:datacircle_browser = ['firefox']  " what o opens a page with (by default the system's own)
```

## Functions

Each function calls the API in the background. The callback gets the API's answer and an error. On a success the error is an empty dict. On a failure the answer is `v:null`. The error holds the API's own words in `message`:

```vim
vim9script
import autoload 'datacircle.vim'

datacircle.Best('email-finder', {limit: 3}, (answer, err) => {
  if !empty(err)
    echoerr err.message
    return
  endif
  for plan in answer.plans
    echo plan.rank plan.provider plan.plan plan.score plan.perThousand
  endfor
})
```

The other functions are `Apis(Done)`, `Plans({api, query, sort, limit, offset}, Done)`, `Provider(provider, Done)` and `Show(kind, args)`. From a legacy vimrc, add the `datacircle#` prefix to each function name, as in `datacircle#Best()`. See `:help datacircle-functions`.

## Datacircle API calls

Each command makes one call to https://api.datacircle.dev/v1 ([the API spec](https://api.datacircle.dev/v1/openapi.json)):

| Command | Call |
|---|---|
| `apis` | `GET /apis` |
| `best <api>` | `GET /apis/{slug}/best` |
| `plans` | `GET /plans` |
| `provider <provider>` | `GET /providers/{slug}` |

The API takes 60 calls a minute from one address. The API data is under CC BY 4.0. Credit [Datacircle](https://datacircle.dev) next to the data on your page.

## Tests

`tests/standin.sh [vim]` runs the tests on a stand-in API. `tests/live.sh [vim]` runs them on Datacircle's API.

## License

MIT
