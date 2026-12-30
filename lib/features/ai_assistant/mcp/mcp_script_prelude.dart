/// The Python that runs before the model's script, inside the sandbox
/// (spec 2026-11-03-mcp-script-design).
///
/// It does four things, in this order:
///
/// 1. caps CPU, memory and file size with `resource`, before any of the
///    model's code runs;
/// 2. keeps the real stdin and stdout for the bridge and points file
///    descriptors 0–2 at /dev/null, with `sys.stdout`/`sys.stderr` on a
///    buffer: a `print` of the script — even one that prints a line shaped
///    like a bridge message — cannot reach the bridge;
/// 3. defines `call_tool`, `ToolError` and one function per MCP tool from
///    `/box/tools.json`;
/// 4. runs `/box/script.py` and sends one `end` message with what it
///    printed and the traceback, if any.
///
/// The wire is one JSON object per line. Python → Dart:
/// `{"t":"call","id":n,"name":"mcp__s__t","args":{…}}` and at last
/// `{"t":"end","ok":bool,"out":"…","err":"…","why":"…"}`, where `why` is the
/// error in one line. Dart → Python:
/// `{"id":n,"ok":bool,"text":"…"}`.
const mcpScriptPrelude = r'''
import io, json, linecache, os, resource, sys, traceback

for _res, _val in (
    (resource.RLIMIT_CPU, 60),
    (resource.RLIMIT_AS, 1 << 30),
    (resource.RLIMIT_FSIZE, 16 << 20),
):
    try:
        resource.setrlimit(_res, (_val, _val))
    except (ValueError, OSError):
        pass

_wire_out = os.fdopen(os.dup(1), "w", encoding="utf-8", buffering=1)
_wire_in = os.fdopen(os.dup(0), "r", encoding="utf-8")
_null = os.open(os.devnull, os.O_RDWR)
for _fd in (0, 1, 2):
    os.dup2(_null, _fd)
_buf = io.StringIO()
sys.stdin = io.StringIO("")
sys.stdout = _buf
sys.stderr = _buf

_OUT_LIMIT = 200000


class ToolError(Exception):
    """A tool call that failed or was refused; str() is the reason."""


class ToolText(str):
    """What a tool answered. Text, and also the JSON object it holds:
    r["key"], r.get("key") and r.json() read it, json.loads(r) still works."""

    def json(self):
        if not hasattr(self, "_parsed"):
            try:
                self._parsed = json.loads(self)
            except ValueError:
                raise TypeError(
                    "the tool answered text, not JSON: %r" % str(self)[:80]
                ) from None
        return self._parsed

    def _object(self):
        value = self.json()
        if not isinstance(value, dict):
            raise TypeError(
                "the tool answered a JSON %s, not an object: use r.json()"
                % type(value).__name__
            )
        return value

    def get(self, key, default=None):
        return self._object().get(key, default)

    def keys(self):
        return self._object().keys()

    def values(self):
        return self._object().values()

    def items(self):
        return self._object().items()

    def __getitem__(self, key):
        if isinstance(key, str):
            return self._object()[key]
        return str.__getitem__(self, key)


_next_id = 0


def call_tool(name, args=None):
    """Call the MCP tool `mcp__<server>__<tool>` with a dict of arguments.

    Returns the tool's text result. Raises ToolError when it fails."""
    global _next_id
    if args is None:
        args = {}
    if not isinstance(args, dict):
        raise ToolError("arguments must be a dict")
    _next_id += 1
    message = {"t": "call", "id": _next_id, "name": str(name), "args": args}
    _wire_out.write(json.dumps(message, default=str) + "\n")
    line = _wire_in.readline()
    if not line:
        raise SystemExit(3)
    reply = json.loads(line)
    if not reply.get("ok"):
        raise ToolError(reply.get("text", ""))
    return ToolText(reply.get("text", ""))


def _function(spec):
    params = spec["params"]

    def tool(*args, **kwargs):
        if len(args) > len(params):
            raise ToolError(
                "%s takes at most %d positional arguments"
                % (spec["py"], len(params))
            )
        merged = dict(zip(params, args))
        merged.update(kwargs)
        return call_tool(
            spec["name"], {k: v for k, v in merged.items() if v is not None}
        )

    tool.__name__ = spec["py"]
    return tool


_ns = {
    "__name__": "__main__",
    "call_tool": call_tool,
    "ToolError": ToolError,
    "json": json,
}
with open("/box/tools.json", encoding="utf-8") as _f:
    for _spec in json.load(_f):
        _ns[_spec["py"]] = _function(_spec)


def _why(error):
    """The error in one line: what it is, not where."""
    said = traceback.format_exception_only(type(error), error)[-1]
    return " ".join(said.split())[:300]


def _where(error):
    """The traceback, with only the lines of the script itself."""
    frames = [
        f
        for f in traceback.extract_tb(error.__traceback__)
        if f.filename == "script.py"
    ]
    head = ["Traceback (most recent call last):\n"] if frames else []
    return "".join(
        head
        + traceback.format_list(frames)
        + traceback.format_exception_only(type(error), error)
    )


_ok, _err, _reason = True, "", ""
try:
    with open("/box/script.py", encoding="utf-8") as _f:
        _code = _f.read()
    # The traceback shows the line that failed, not only its number.
    linecache.cache["script.py"] = (
        len(_code),
        None,
        _code.splitlines(True),
        "script.py",
    )
    exec(compile(_code, "script.py", "exec"), _ns)
except SystemExit as _e:
    if _e.code not in (None, 0):
        _ok, _err = False, "SystemExit(%r)" % (_e.code,)
except BaseException as _e:
    _ok, _err, _reason = False, _where(_e), _why(_e)

_wire_out.write(
    json.dumps(
        {
            "t": "end",
            "ok": _ok,
            "out": _buf.getvalue()[:_OUT_LIMIT],
            "err": _err,
            "why": _reason,
        }
    )
    + "\n"
)
_wire_out.flush()
''';
