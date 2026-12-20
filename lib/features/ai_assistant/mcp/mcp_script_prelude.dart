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
/// `{"t":"end","ok":bool,"out":"…","err":"…"}`. Dart → Python:
/// `{"id":n,"ok":bool,"text":"…"}`.
const mcpScriptPrelude = r'''
import io, json, os, resource, sys, traceback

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
    return reply.get("text", "")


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

_ok, _err = True, ""
try:
    with open("/box/script.py", encoding="utf-8") as _f:
        _code = _f.read()
    exec(compile(_code, "script.py", "exec"), _ns)
except SystemExit as _e:
    if _e.code not in (None, 0):
        _ok, _err = False, "SystemExit(%r)" % (_e.code,)
except BaseException:
    _ok, _err = False, traceback.format_exc()

_wire_out.write(
    json.dumps(
        {"t": "end", "ok": _ok, "out": _buf.getvalue()[:_OUT_LIMIT], "err": _err}
    )
    + "\n"
)
_wire_out.flush()
''';
