#!/usr/bin/env python3
"""What is inside a window, for the Core's `computer` tool.

Reads the accessibility tree (AT-SPI) of one window of one application and
acts on its elements by name: press a button, fill a field. The app starts
it as a separate process with a time limit, so an application that does
not answer cannot freeze the app or the desktop.

    brainiac_atspi.py tree     --pid PID [--title T] [--max N]
    brainiac_atspi.py act      --pid PID [--title T] --ref REF [--action A]
    brainiac_atspi.py set-text --pid PID [--title T] --ref REF --text TEXT
    brainiac_atspi.py extents  --pid PID [--title T] --ref REF

A REF is the path of child indices from the window, as `tree` prints it
("e3.1.4"). Output: one JSON object on stdout; {"error": ...} on failure.
Coordinates are relative to the window (on Wayland the screen ones are
not known to the application).

Spec: docs/superpowers/specs/2026-12-16-core-companion-design.md
"""

import argparse
import json
import sys

try:
    import gi

    gi.require_version("Atspi", "2.0")
    from gi.repository import Atspi
except (ImportError, ValueError) as e:  # pragma: no cover - machine without it
    print(json.dumps({"error": f"AT-SPI is not available here: {e}"}))
    sys.exit(0)

# Elements that say something or can be used; the rest is layout.
USEFUL_ROLES = {
    "push button", "toggle button", "check box", "radio button", "menu item",
    "check menu item", "radio menu item", "menu", "combo box", "entry",
    "password text", "text", "spin button", "slider", "link", "list item",
    "table cell", "tree item", "page tab", "label", "heading", "paragraph",
    "document web", "document frame", "image", "icon", "tool bar", "dialog",
    "alert", "notification", "status bar", "search box",
}
STATES = {
    Atspi.StateType.FOCUSED: "focused",
    Atspi.StateType.CHECKED: "checked",
    Atspi.StateType.SELECTED: "selected",
    Atspi.StateType.EXPANDED: "expanded",
    Atspi.StateType.EDITABLE: "editable",
}


def find_window(pid, title):
    desktop = Atspi.get_desktop(0)
    apps = [
        desktop.get_child_at_index(i) for i in range(desktop.get_child_count())
    ]
    app = next((a for a in apps if a and a.get_process_id() == pid), None)
    if app is None:
        return None
    windows = [
        app.get_child_at_index(i) for i in range(app.get_child_count())
    ]
    windows = [w for w in windows if w is not None]
    if title:
        named = [w for w in windows if (w.get_name() or "") == title]
        if named:
            return named[0]
    active = [
        w for w in windows
        if w.get_state_set().contains(Atspi.StateType.ACTIVE)
    ]
    return (active or windows or [None])[0]


def resolve(window, ref):
    node = window
    for part in ref.lstrip("e").split("."):
        if part == "":
            continue
        index = int(part)
        if index < 0 or index >= node.get_child_count():
            return None
        node = node.get_child_at_index(index)
        if node is None:
            return None
    return node


def actions_of(node):
    try:
        action = node.get_action_iface()
    except Exception:  # noqa: BLE001 - toolkits throw anything here
        return []
    if action is None:
        return []
    return [action.get_action_name(i) for i in range(action.get_n_actions())]


def extents_of(node):
    try:
        component = node.get_component_iface()
        if component is None:
            return None
        r = component.get_extents(Atspi.CoordType.WINDOW)
        return {"x": r.x, "y": r.y, "width": r.width, "height": r.height}
    except Exception:  # noqa: BLE001
        return None


def text_of(node):
    try:
        text = node.get_text_iface()
        if text is None:
            return None
        return text.get_text(0, min(text.get_character_count(), 200))
    except Exception:  # noqa: BLE001
        return None


def tree(window, limit):
    nodes = []

    def visit(node, ref, depth):
        if node is None or len(nodes) >= limit or depth > 40:
            return
        states = node.get_state_set()
        if not states.contains(Atspi.StateType.SHOWING) and ref:
            return
        role = node.get_role_name() or ""
        name = (node.get_name() or "").strip()
        if role in USEFUL_ROLES and (name or role in ("entry", "text",
                                                       "password text")):
            item = {"ref": "e" + ref, "role": role, "name": name[:120]}
            flags = [w for s, w in STATES.items() if states.contains(s)]
            if flags:
                item["states"] = flags
            acts = actions_of(node)
            if acts:
                item["actions"] = acts
            if role not in ("password text",):
                value = text_of(node)
                if value and value != name:
                    item["text"] = value
            box = extents_of(node)
            if box:
                item["box"] = box
            nodes.append(item)
        for i in range(node.get_child_count()):
            visit(node.get_child_at_index(i), f"{ref}.{i}" if ref else str(i),
                  depth + 1)

    visit(window, "", 0)
    return nodes


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("command", choices=["tree", "act", "set-text",
                                            "extents"])
    parser.add_argument("--pid", type=int, required=True)
    parser.add_argument("--title", default="")
    parser.add_argument("--ref", default="")
    parser.add_argument("--action", default="")
    parser.add_argument("--text", default="")
    parser.add_argument("--max", type=int, default=300)
    args = parser.parse_args()

    Atspi.set_timeout(3000, 10000)
    window = find_window(args.pid, args.title)
    if window is None:
        return {"error": "That window does not expose its accessibility "
                         "tree (or is gone)."}
    if args.command == "tree":
        return {"window": window.get_name() or "",
                "nodes": tree(window, max(10, min(args.max, 1500)))}

    node = resolve(window, args.ref)
    if node is None:
        return {"error": f"No element {args.ref}: read the window again."}
    if args.command == "extents":
        box = extents_of(node)
        return {"box": box} if box else {"error": "No position known."}
    if args.command == "set-text":
        editable = node.get_editable_text_iface()
        if editable is None:
            return {"error": f"{args.ref} is not a text field."}
        editable.set_text_contents(args.text)
        return {"ok": True}
    names = actions_of(node)
    if not names:
        return {"error": f"{args.ref} has no action: click its position "
                         "instead."}
    wanted = args.action or next(
        (n for n in names if n in ("click", "press", "activate", "toggle",
                                   "jump")), names[0])
    if wanted not in names:
        return {"error": f"{args.ref} has no action {wanted}: {names}."}
    node.get_action_iface().do_action(names.index(wanted))
    return {"ok": True, "action": wanted}


if __name__ == "__main__":
    try:
        result = main()
    except Exception as e:  # noqa: BLE001
        result = {"error": f"{type(e).__name__}: {e}"}
    print(json.dumps(result, ensure_ascii=False))
