/// What a Blood project starts with (spec 2026-12-30-blood-stack-design):
/// its files, and the short guide its agents read.
///
/// Blood is a young language that changes with every version: no model knows
/// it from its training, so every project carries the guide, and is pinned
/// to the version it was created with. The guide is shortened from Blood's
/// own agent skill, MIT, © 2026 Anomaly: notice in THIRD_PARTY_NOTICES.md.
library;

import 'recipe.dart';

/// The guide's name: `.brainiac/skills/<this>.md`, and `/<this>` in chat.
const bloodSkillName = 'blood';

/// Words that cannot name a package: the language's keywords, the two names
/// of its own library and those of the packages below. Read from Blood 0.0.28,
/// by trying them.
const _bloodReserved = {
  'break', 'const', 'continue', 'else', 'ensures', 'enum', 'false', 'fn', //
  'for', 'if', 'let', 'loop', 'match', 'move', 'mut', 'namespace', 'priv',
  'region', 'return', 'self', 'struct', 'test', 'true', 'while',
  'std', 'cli',
  // The packages the projects use.
  'http', 'sql', 'mcp', 'schedule', 'tls', 'bsqlite', 'jsonrpc',
};

/// The package name of the project [slug] (already `[a-z][a-z0-9_]*`).
String bloodPackageName(String slug) =>
    _bloodReserved.contains(slug) ? '${slug}_app' : slug;

/// A command with one subcommand and its tests.
Map<String, String> bloodCliFiles(RecipeContext c) => _bloodFiles(c, _main);

/// A small API on this computer, its notes in SQLite.
Map<String, String> bloodApiFiles(RecipeContext c) =>
    _bloodFiles(c, _api, deps: _apiDeps, ignore: '/api.db\n/api.db-*\n');

/// An MCP server over stdio with one tool.
Map<String, String> bloodMcpFiles(RecipeContext c) =>
    _bloodFiles(c, _mcp, deps: _mcpDeps);

Map<String, String> _bloodFiles(
  RecipeContext c,
  String main, {
  String deps = '',
  String ignore = '',
}) {
  final name = bloodPackageName(c.slug);
  return {
    'package.blood':
        'Package {\n'
        '    name: "$name"\n'
        '    version: "0.1.0"\n'
        // Filled with the version on this computer: another one may not
        // read this code.
        '    toolchain: "$kToolVersionMark"\n'
        '    entry: "$name.main"\n'
        '$deps'
        '}\n',
    'main.blood': main.replaceAll('__NAME__', name),
    '.gitattributes': '*.blood text eol=lf\n',
    '.gitignore': '.blood/\n/$name\n*.exe\n*.pdb\n*.o\n*.obj\n$ignore',
  };
}

/// What each package may touch, as `blood pkg add` asks for it: a package
/// gets nothing that is not written here.
const _apiDeps = '''
    deps: [
        Dep { name: "http", source: .Blood, caps: [.Clock, .Fs, .Net, .Process, .Random, .Scheduler] }
        Dep { name: "sql", source: .Blood, caps: [.Clock] }
        Dep { name: "sql.sqlite", source: .Blood, caps: [.Clock, .Fs, .Random, .Stdio] }
    ]
    grants: [
        Grant { via: ["http", "schedule"], source: .Blood, caps: [.Clock] }
        Grant { via: ["http", "tls"], source: .Blood, caps: [.Fs] }
        Grant { via: ["http", "tls.io"], source: .Blood, caps: [.Fs, .Net] }
        Grant { via: ["sql.sqlite", "bsqlite"], source: .Blood, caps: [.Clock, .Fs, .Random, .Stdio] }
    ]
''';

const _mcpDeps = '''
    deps: [
        Dep { name: "mcp", source: .Blood }
        Dep { name: "mcp.stdio", source: .Blood, caps: [.Stdio] }
    ]
''';

const _api = r'''
namespace __NAME__

@derive(std.Json, sql.Row, Eq, Show)
pub struct Note { pub id: i64, pub text: str }

/// A note before it is saved.
@derive(std.Json)
pub struct NoteDraft { pub text: str }

@derive(Copy, std.Json, Eq, Show)
pub struct Health { pub ok: bool }

/// The database did not answer: the caller gets a 500, never the details.
@derive(Copy) pub struct StoreError {}

impl http.Status for StoreError {
    fn status(_e: Self) -> u16 { 500 }
}

/// One function for each address of the API.
@derive(http.Api)
pub service Notes {
    @http.get(path: "/health")
    fn health() -> Health

    @http.get(path: "/notes")
    fn list() -> Vec<Note> fails { StoreError }

    @http.get(path: "/notes/{id}")
    fn get(id: i64) -> Note fails { std.NotFound, StoreError }

    @http.post(path: "/notes", status: 201)
    @http.body(note)
    fn add(note: NoteDraft) -> Note fails { StoreError }
}

/// The notes, in SQLite.
layer Notes.Stored: Notes needs { sql.Db } {
    fn health() -> Health { Health { ok: true } }

    fn list() -> Vec<Note> fails { StoreError } {
        sql"SELECT id, text FROM notes ORDER BY id".query_as<Note>() catch { _ => fail StoreError {} }
    }

    fn get(id: i64) -> Note fails { std.NotFound, StoreError } {
        let found = sql"SELECT id, text FROM notes WHERE id = $id".query_opt<Note>() catch { _ => fail StoreError {} }
        found ?? fail std.NotFound {}
    }

    fn add(note: NoteDraft) -> Note fails { StoreError } {
        sql"INSERT INTO notes(text) VALUES(${note.text}) RETURNING id, text".returning_one<Note>() catch { _ => fail StoreError {} }
    }
}

/// Creates the tables. To change them later add a version, never edit one.
fn prepare() needs { sql.Db } fails { sql.Error } {
    let steps: Vec<sql.Migration> = [
        sql.Migration { version: 1, name: "create_notes", up: "CREATE TABLE notes(id INTEGER PRIMARY KEY, text TEXT NOT NULL)" },
    ]
    let _ = sql.migrate(steps)?
}

/// `blood run -- 8080`: only this computer can reach it.
pub fn main() -> u8 fails { std.sys.IoError, sql.Error, http.RouteConflict } {
    provide { std.sys.Host } {
        let args = std.os.args()
        let port = if args.len() > 0 { std.num.parse_u64(args[0]) ?? 0 } else { 8080 }
        if port == 0 || port > 65535 {
            std.sys.Stdio.eprintln("usage: __NAME__ [port]")
            return 2
        }
        provide { sql.sqlite.Open("api.db", .{}), Notes.Stored, Notes.Http.App } {
            prepare()?
            std.sys.Stdio.eprintln("http://127.0.0.1:$port")
            http.serve(port.to_u16())?
        }
    }
    0
}

test "a note is saved and read back" {
    provide { std.sys.Clock.Live, std.sys.Random.Live, sql.sqlite.Memory, Notes.Stored, Notes.Http.App, http.Call.Loopback } {
        prepare()?
        let api = Notes.Http.Client { base: "http://local" }
        assert api.health()?.ok
        let made = api.add(NoteDraft { text: "milk" })?
        assert api.get(made.id)? == made
        assert api.list()?.len() == 1
        assert http.call(.Get, "/notes/99").status == 404
    }
}

''';

const _mcp = r'''
namespace __NAME__

// A server of tools for an agent: `blood build`, then give the program's full
// path to the client (BrainiacPlus: Impostazioni, Strumenti, Server MCP).
// Standard output belongs to the protocol: messages go to `eprintln`.

@derive(std.Json)
@std.Json(deny_unknown_fields)
struct CountArgs { text: str }

/// What the assistant sees: one `mcp.Tool` for each thing this server does.
priv fn catalog() -> mcp.Catalog fails { mcp.Error } {
    let text = mcp.Schema.parse(
        r#"{"type":"object","properties":{"text":{"type":"string","description":"The text to count"}},"required":["text"]}"#,
    )?
    mcp.Catalog.new(tools: [
        mcp.Tool.new("count_words", "Count the words and the lines of a text.", move text),
    ])?
}

/// The answer of the tool the call names.
priv fn answer(call: mcp.Tool.Call) -> mcp.Tool.Result {
    match try call.decode<CountArgs>() {
        .Ok(args) => mcp.Tool.Result.text(count(args.text)),
        .Err(bad) => mcp.Tool.Result.error(bad.format()),
    }
}

/// `3 words, 1 lines`.
pub fn count(text: str) -> str {
    let words: u64 = 0
    for line in text.lines() {
        for word in line.split(" ") {
            if !word.trim().is_empty() {
                words += 1
            }
        }
    }
    "$words words, ${text.lines().len()} lines"
}

priv fn serve() needs { std.sys.Stdio } fails { mcp.Error, mcp.stdio.Error } {
    let session = mcp.Session.new(mcp.Session.Config.new("__NAME__", "0.1.0"), catalog()?)?
    let runner = mcp.stdio.Runner.new()
    while runner.next(mut session)? is .Some(event) {
        match move event {
            .CallTool(call) => {
                let _ = session.reply_tool(call.id, answer(call))
            }
            _ => ()
        }
    }
}

pub fn main() -> u8 {
    provide { std.sys.Host } {
        serve() catch {
            mcp.Error { message, .. } => { std.sys.Stdio.eprintln("__NAME__: $message"); return 1 }
            mcp.stdio.Error { message, .. } => { std.sys.Stdio.eprintln("__NAME__: $message"); return 1 }
        }
    }
    0
}

test "counts words and lines" {
    assert count("one two\nthree") == "3 words, 2 lines"
    assert count("") == "0 words, 0 lines"
}

test "the tools are described as MCP wants them" {
    assert (try catalog()) is .Ok(_)
}
''';

const _main = r'''
namespace __NAME__

/// The arguments do not say what to do.
@derive(Copy) pub struct Usage {}

/// What the arguments ask for: `greet [name] [--loud]`.
pub fn run(args: [str]) -> str fails { Usage } {
    if args.len() == 0 || args[0] != "greet" {
        fail Usage {}
    }
    let name = "mondo"
    let loud = false
    for arg in args[1..] {
        if arg == "--loud" {
            loud = true
        } else {
            name = arg.clone()
        }
    }
    greeting(name, loud)
}

priv fn greeting(name: str, loud: bool) -> str {
    let mark = if loud { "!!!" } else { "!" }
    "Ciao, $name$mark"
}

pub fn main() -> u8 fails { std.sys.IoError } {
    provide { std.sys.Host } {
        let text = run(std.os.args()) catch {
            Usage {} => {
                std.sys.Stdio.eprintln("usage: __NAME__ greet [name] [--loud]")
                return 2
            }
        }
        std.sys.Stdio.write_out("$text\n")?
    }
    0
}

test "greets the world by default" {
    assert run(["greet"])? == "Ciao, mondo!"
}

test "greets by name and can shout" {
    assert run(["greet", "Ada"])? == "Ciao, Ada!"
    assert run(["greet", "Ada", "--loud"])? == "Ciao, Ada!!!"
}

test "without a command it says how to use it" {
    assert (try run([])) is .Err(_)
}
''';

/// Under the 6000 characters the skill tool returns, for small local models.
const bloodSkill = r'''
---
description: Scrivere, provare e correggere codice Blood: la sintassi che cambia rispetto a Rust e gli altri, la libreria, gli errori comuni.
when: si tocca un file .blood, package.blood o workspace.blood, o c'è un errore del compilatore Blood
---
# Blood

Young language (pre-alpha): do not trust memory, and never write Rust in it.
The compiler ships its own documentation, offline:

- `blood guide list`, then `blood guide language|std|effects|ownership|testing|packages|traps`
- `blood map --sig 'std.text.*'` lists signatures; `blood show --docs NAME` explains one
- `blood pkg search WORD` before writing a helper: csv, json, http, sql… exist

Loop: edit, `blood test`. Before saying done: `blood check && blood lint && blood test`.
There is no formatter: 4 spaces, one statement a line, no `;`.

## Write this, not that

| Write | Not |
|---|---|
| `let i = 0` (always mutable), `i += 1` | `let mut` |
| `pub fn`, `priv fn` | a bare `fn` |
| `fn f(x: T) -> U needs { S } fails { E }` | `needs`/`fails` before `->`, `Result<U, E>` |
| `fail Usage {}`, `fail .Bad { at: 0 }` | `return Err(..)` |
| `f()?`, `f() ?? v`, `f() catch { E { .. } => v }` | `.unwrap()` |
| `.Some(x)`, `.None`, `.Ok(x)`, `.Err(e)` | `Some(x)`, `Option::Some` |
| `if x is .Some(v)`, `let .Some(v) = x else { return }` | `if let` |
| `std.text.join(..)`, dots everywhere | `::`, `use`, `import` |
| `"hi $name (${u.age + 1})"`, `s.push(t)` | `format!`, `+` on strings |
| `x.to_u64()` | `x as u64` |
| `xs.filter { x => x.ok }`, type `A -> B` | `\|x\| x.ok` |
| `f(mut x)`, `f(move x)` at the call too | `f(&mut x)` |
| `[]`, `Vec.filled(n, 0)`, `Map.new()` | `vec![]` |
| `m.get_view(k)` or `m.get_cloned(k)` → Option | `m.get(k)` (it fails), `m[k]` |
| `s.len()`, `v.is_empty()` | `s.len` |

- A parameter borrows; `mut` edits it, `move` takes it. Keep a borrowed value with `.clone()`, a view with `.to_owned()`, a slice with `.to_vec()`.
- `@derive(Copy)` on small structs, `@derive(Eq, Show)` to compare and print. `.clone()` is built in.
- `match` covers every case; `for x in xs`, `for i in 0..n`, `for x in mut xs` to edit in place.
- A list literal is a fixed array: write `let v: Vec<u64> = [1, 2]` for one that grows or has `.filter`.
- A `catch` arm names the type: `catch { Fault.Bad { .. } => 0 }`, not `.Bad`.
- `v[i]` stops the program when out of range. Integer overflow does too.

## Reaching the system

Files, output, arguments, network are capabilities. `main` provides them, the
functions that use them say so:

```blood
fn load(path: str) -> str needs { std.sys.Fs } fails { std.sys.IoError, std.Malformed } {
    std.sys.Fs.read_text(path)?
}

pub fn main() fails { std.sys.IoError, std.Malformed } {
    provide { std.sys.Host } {
        let args = std.os.args()          // args[0] is the first argument, not the program
        std.sys.Stdio.write_out(load(args[0])?)?
    }
}
```

- `std.sys.Stdio.eprintln(s)` for errors; `main() -> u8` returns the exit code.
- Numbers: `std.num.parse_u64(s)?` fails with `std.Malformed` and `std.Overflow`.
- JSON: `@derive(std.Json)`, `std.json.encode(x)`, `std.json.decode<T>(s)?`.

## Tests

`test "name" { assert f(1)? == 2 }` beside the code or in `x_tests.blood`.
A failure: `assert (try f(0)) is .Err(_)`. Files: `provide { std.sys.MemFs }`.
Keep the logic in functions that return values, and `main` thin.

## Packages and versions

- `blood pkg add csv --dry-run`, then without it. It may print `Grant`s: add them to `package.blood`, run it again.
- `toolchain: "X.Y.Z"` in `package.blood` fixes the compiler of this project. Never change it unless asked. To move: commit, `blood rewrite --to X.Y.Z` shows the changes, `--apply` writes them, then run the check.
- In `package.blood`, `caps` says what a package may touch and `grants` what its own packages may: a new one gets only what it needs.
- `sql"SELECT … WHERE id = $id"` binds `$id` as a parameter: never build a query by joining strings.
- «toolchain X is not installed»: tell the person, do not remove the line.

## Limits to say out loud

No compatibility before 1.0; the ownership check still has gaps; the crypto
and TLS written in Blood are unaudited. Not for passwords, payments or
personal data. Native on Linux, Mac with Apple silicon, Windows (experimental).
''';
