#!/usr/bin/env python3
"""`ui.notify` (note n62) through the real binary, a scripted provider and a PTY.

Scripts/probe-notify.py .build/release/ask

With `"notification"` in Ghostty: focus reports are asked for; a turn that ends before the terminal says anything of its focus is
told with OSC 9; one that ends while the terminal says it is focused is not; once it says focus is lost, again. With the setting off,
no OSC 9 is sent; focus reports are still asked for, since focus also decides the shimmer and the process's role (a4e0c553).
"""
import importlib.util
import json
import os
import re
import sys
import tempfile
import time

HERE = os.path.dirname(os.path.abspath(__file__))
spec = importlib.util.spec_from_file_location("probe_folding", os.path.join(HERE, "probe-folding.py"))
folding = importlib.util.module_from_spec(spec)
spec.loader.exec_module(folding)
agent = folding.agent

FOCUS = b"\x1b[?1004h"


def notes(raw):
    # The tab title leads the notice: the workspace, or the conversation's name once it has one.
    return len(re.findall(rb"\x1b\]9;ask \xc2\xb7 [^\x1b\x07]*: done\x1b\\", raw))


def run(notify):
    with tempfile.TemporaryDirectory() as root:
        project, config = os.path.realpath(root) + "/project", root + "/config"
        os.makedirs(project)
        os.makedirs(config + "/ask")
        ui = {"inputPrefix": "ask> ", "tint": "off", "separator": "off", "padding": "off"}
        if notify:
            ui["notify"] = notify
        with open(config + "/ask/config.json", "w") as file:
            json.dump({"ui": ui}, file)
        server = agent.Server([agent.turn([("text", f"Answer {n}.")], "end_turn") for n in (1, 2, 3)])
        environment = agent.environment(root + "/state", server.url, config=config)
        environment.update(TERM="xterm-256color", LANG="en_US.UTF-8", TERM_PROGRAM="ghostty", TERM_PROGRAM_VERSION="1.2.0")
        environment.pop("TMUX", None)
        terminal = None
        try:
            terminal = folding.Terminal(project, environment, columns=110)
            terminal.until(lambda: "ask>" in terminal.text())
            counts = []
            for number, focus in [(1, b""), (2, b"\x1b[I"), (3, b"\x1b[O")]:
                if focus:
                    terminal.send(focus)
                    # Let the focus report land before the turn that it decides about ends.
                    time.sleep(0.3)
                    terminal.pump()
                terminal.send(f"question {number}\r".encode())
                terminal.until(lambda: f"Answer {number}." in terminal.text())
                terminal.until(lambda: "ask>" in terminal.text())
                for _ in range(10):
                    terminal.pump()
                counts.append(notes(bytes(terminal.raw)))
            return bytes(terminal.raw), counts
        except (AssertionError, StopIteration, ValueError, IndexError):
            if terminal:
                print(terminal.text(), file=sys.stderr)
            raise
        finally:
            if terminal:
                terminal.close()
            server.httpd.shutdown()


def main():
    check = folding.check
    raw, counts = run("notification")
    check("on: focus reports are asked for", FOCUS in raw)
    check("a turn ending before the terminal says anything of focus is told", counts[0] == 1)
    check("one ending while the terminal is focused is not", counts[1] == 1)
    check("once focus is lost, again", counts[2] == 2)
    raw, counts = run(None)
    check("off: no notification", b"\x1b]9;" not in raw.replace(b"\x1b]9;4;", b""))


if __name__ == "__main__":
    main()
