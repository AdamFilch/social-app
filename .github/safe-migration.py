#!/usr/bin/env python3
import json
import re
import subprocess
import sys
from pathlib import Path

MIGRATIONS = "supabase/migrations/"
TESTS = "supabase/tests/"
TEST_FILES = (".sql", ".psql", ".expect")
NAME = r"(?:public|private)\.[a-z_][a-z0-9_]*"
TOKEN = re.compile(
    r"--[^\n]*|/\*|(?P<escape>\b[eu]&?'|\bu&\")|'(?:[^']|'')*'|\"(?:[^\"]|\"\")*\""
    r"|(?P<tag>\$(?:[a-z_][a-z0-9_]*)?\$)|;|.",
    re.S | re.I,
)
DYNAMIC = re.compile(r"\b(execute|dblink\w*|set_config|\w+_to_xml\w*)\b", re.I)
INTERNAL = re.compile(r"\b(auth\.(?!(?:uid|jwt|role)\b)|vault\.|storage\.|net\.|cron\.)", re.I)
DDL = re.compile(r"\b(create|alter|drop|truncate|grant|revoke|copy)\b", re.I)
SIMPLE_DEFAULT = re.compile(
    r"\bdefault (?:''(?:::[a-z_.]+)?|-?[0-9.]+|true|false|null|now\(\)|gen_random_uuid\(\))(?= |$)"
)


class Unsafe(Exception):
    pass


def statements(sql):
    out, raw, code, bodies, at = [], "", "", [], 0
    while at < len(sql):
        match = TOKEN.match(sql, at)
        text, at = match.group(), match.end()
        if match.group("escape"):
            raise Unsafe("an escape string can't be checked")
        if text == "/*":
            end = sql.find("*/", at)
            if end < 0 or "/*" in sql[at:end]:
                raise Unsafe("a block comment can't be checked")
            at, code = end + 2, code + " "
            continue
        if text.startswith("--"):
            code += " "
            continue
        if match.group("tag"):
            if re.search(r"[\w$]$", code):
                raise Unsafe("a quoted body can't be checked")
            end = sql.find(text, at)
            if end < 0:
                raise Unsafe("a quoted body is not closed")
            bodies.append(sql[at:end])
            raw += text + sql[at:end] + text
            at, code = end + len(text), code + "$$"
            continue
        if text == ";":
            out.append((raw.strip(), " ".join(code.split()), bodies))
            raw, code, bodies = "", "", []
            continue
        raw += text
        if text[0] == "'":
            if len(text) == 1:
                raise Unsafe("a string is not closed")
            code += "''"
        elif text[0] == '"':
            code += text
        else:
            code += text.lower()
    if code.strip():
        out.append((raw.strip(), " ".join(code.split()), bodies))
    return [item for item in out if item[1]]


def split_commas(text):
    parts, depth, start = [], 0, 0
    for i, char in enumerate(text):
        depth += (char == "(") - (char == ")")
        if char == "," and depth == 0:
            parts.append(text[start:i].strip())
            start = i + 1
    return [*parts, text[start:].strip()]


def check_columns(actions):
    for action in split_commas(actions):
        if not action.startswith("add column "):
            return "changes an existing table"
        if "default" in action.split() and not SIMPLE_DEFAULT.search(action):
            return "a new column has a computed default"
        if "not null" in action and " default " not in action:
            return "a new column is required but has no default"
        if re.search(r"\b(generated|primary key|unique)\b", action):
            return "a new column adds a constraint that existing rows can break"
    return None


def check_function(code, bodies):
    if len(bodies) != 1 or " as $$" not in code:
        return "a function body can't be checked"
    if not re.search(r"\blanguage (sql|plpgsql)\b", code):
        return "a function is not written in sql or plpgsql"
    if DYNAMIC.search(bodies[0]):
        return "a function builds SQL while it runs"
    if INTERNAL.search(bodies[0]):
        return "a function uses sign-in, storage, secret or network internals"
    if DDL.search(bodies[0]):
        return "a function changes tables or permissions"
    return None


def check_migration(sql, protected, closed_by_default, existing=frozenset()):
    reasons, tables, functions, locked, closed = [], set(), set(), set(), set()
    for name in protected:
        if re.search(rf"\b{re.escape(name)}\b", sql, re.I):
            reasons.append(f"mentions the protected table {name}")
    try:
        parsed = statements(sql)
    except Unsafe as error:
        return [*reasons, str(error)], tables, functions

    for _, code, bodies in parsed:
        problem = None
        if bodies and not code.startswith("create function "):
            problem = f"has a statement that is not on the safe list: {code[:60]}"
        elif match := re.fullmatch(rf"create table ({NAME}) ?\((.*)\)", code):
            if re.search(r"(^|, ?)like ", match[2]):
                problem = "copies another table"
            tables.add(match[1])
        elif re.fullmatch(rf"create type {NAME} as (enum )?\(.*\)", code):
            pass
        elif match := re.match(rf"create (unique )?index [a-z_][a-z0-9_]* on ({NAME})[ (]", code):
            if match[1] and match[2] not in tables:
                problem = f"adds a unique index to the existing table {match[2]}"
        elif match := re.match(rf"create function ({NAME}) ?\(", code):
            problem = check_function(code, bodies)
            if match[1] in existing:
                problem = f"adds another version of the existing function {match[1]}"
            functions.add(match[1])
        elif match := re.match(rf'create policy (?:"[^"]+"|[a-z_][a-z0-9_]*) on ({NAME}) (.*)', code):
            if match[1] not in tables:
                problem = f"adds an access rule to the existing table {match[1]}"
            elif not re.search(r"\bto authenticated( using\b| with check\b|$)", match[2].split("(")[0].strip()):
                problem = "an access rule is not limited to signed-in users"
        elif match := re.fullmatch(rf"alter table ({NAME}) enable row level security", code):
            locked.add(match[1])
        elif match := re.fullmatch(rf"alter table ({NAME}) (.*)", code):
            problem = check_columns(match[2])
        elif match := re.fullmatch(
            r"(grant|revoke) (.+?) on (function |table )?(.+) (?:to|from) ([a-z_, ]+)", code
        ):
            action, rights, kind, targets, roles = match.groups()
            names = {re.sub(r" ?\(.*", "", target, flags=re.S) for target in split_commas(targets)}
            roles = {role.strip() for role in roles.split(",")}
            if not names <= (functions if kind == "function " else tables):
                problem = "changes permissions on something that already exists"
            elif action == "grant" and not roles <= {"authenticated", "service_role"}:
                problem = "gives permissions to more than signed-in users"
            elif action == "grant" and not re.fullmatch(
                r"(select|insert|update|delete|execute)( ?\([a-z0-9_, ]+\))?"
                r"(, ?(select|insert|update|delete)( ?\([a-z0-9_, ]+\))?)*",
                rights,
            ):
                problem = "gives broad permissions"
            elif action == "revoke" and kind == "function " and rights in ("all", "execute"):
                if {"public", "anon"} <= roles:
                    closed |= names
        else:
            problem = f"has a statement that is not on the safe list: {code[:60]}"
        if problem:
            reasons.append(problem)

    reasons += [f"{name} has no row level security" for name in sorted(tables - locked)]
    if not closed_by_default:
        exposed = sorted(name for name in functions - closed if name.startswith("public."))
        reasons += [f"{name} can be called by signed-out users" for name in exposed]
    return reasons, tables, functions


def only_plan_changed(file):
    removed = [line[1:] for line in file.get("patch", "").splitlines() if line.startswith("-")]
    return len(removed) == file["deletions"] and all(
        re.fullmatch(r"\s*select (\* from )?plan\(\d+\);\s*", line, re.I) for line in removed
    )


def check_tests(tests, tables, functions):
    reasons, refusals = [], ""
    everything = "\n".join(tests)
    for sql in tests:
        try:
            parsed = statements(sql)
        except Unsafe:
            continue
        refusals += "\n".join(
            raw
            for raw, _, _ in parsed
            if re.search(r"\bthrows_(ok|like|matching)\b", raw) and re.search(r"42501|P0001", raw)
        )
    for name in sorted(tables):
        if not re.search(rf"\b{re.escape(name)}\b", everything, re.I):
            reasons.append(f"no changed test names the new table {name}")
    for name in sorted(functions):
        if name.startswith("public.") and not re.search(rf"\b{re.escape(name)}\b", refusals, re.I):
            reasons.append(f"no changed test proves that {name} refuses a wrong user")
    return reasons


def review(files, read, protected, closed_by_default, existing=frozenset()):
    reasons, tests, tables, functions = [], [], set(), set()
    for file in files:
        path = file["filename"]
        if file.get("previous_filename", "").startswith((MIGRATIONS, TESTS)):
            reasons.append(f"{path}: renamed from {file['previous_filename']}")
        elif path.startswith(TESTS):
            if file["status"] not in ("added", "modified") or not path.endswith(TEST_FILES):
                reasons.append(f"{path}: {file['status']} test file")
            elif file["deletions"] and not only_plan_changed(file):
                reasons.append(f"{path}: removes lines from a test")
            else:
                tests.append(read(path))
        elif path.startswith(MIGRATIONS):
            if file["status"] != "added" or not path.endswith(".sql"):
                reasons.append(f"{path}: not a new migration")
                continue
            found, new_tables, new_functions = check_migration(
                read(path), protected, closed_by_default, existing
            )
            reasons += [f"{path}: {reason}" for reason in found]
            tables |= new_tables
            functions |= new_functions
    return reasons + check_tests(tests, tables, functions)


def main():
    repo, sha, protected, *flags = sys.argv[1:]

    def read(path):
        return subprocess.run(
            ["gh", "api", "-H", "Accept: application/vnd.github.raw", f"repos/{repo}/contents/{path}?ref={sha}"],
            check=True, capture_output=True, text=True,
        ).stdout

    migrations = Path(__file__).resolve().parents[1] / MIGRATIONS
    existing = {
        name.lower()
        for path in migrations.glob("*.sql")
        for name in re.findall(rf"create (?:or replace )?function ({NAME})", path.read_text(), re.I)
    }
    for reason in review(
        json.load(sys.stdin), read, protected.split(","), "--closed-by-default" in flags, existing
    ):
        print(reason)


if __name__ == "__main__":
    main()
