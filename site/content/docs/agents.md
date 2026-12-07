---
title: Coding agents
weight: 50
description: The skill, and what makes the command line a good fit for agents.
---

A coding agent that can run commands can use a toplevel the way you do: try
an expression, check a type before running anything, read the docs of a
library function, load the file it just edited. The commands are made for
that. A server keeps the toplevel's state between calls, every command
takes `--format json`, `--timeout` keeps a loop from hanging the agent, and
the exit status says how it went.

{{< cast "cli" >}}

[`skills/neotop/SKILL.md`](https://github.com/bbatsov/neotop/blob/main/skills/neotop/SKILL.md)
is a skill that teaches agents the workflow. Codex, Gemini CLI, Cursor and
GitHub Copilot read skills from `~/.agents/skills`, and Claude Code from
`~/.claude/skills`:

```shell
mkdir -p ~/.agents/skills/neotop
curl -fsSL -o ~/.agents/skills/neotop/SKILL.md \
  https://raw.githubusercontent.com/bbatsov/neotop/main/skills/neotop/SKILL.md
```

To give everyone working on a project the skill, commit it to the project
as `.agents/skills/neotop/SKILL.md`, or `.claude/skills/neotop/SKILL.md`
for Claude Code.

Start a server in the project first, with `neotop server` or `neotop server
--dune`, so there's something to talk to. The commands find it through its
port file, so the agent has to run in the project's directory.

For an agent without skills, a few lines in the project's `AGENTS.md` (or
`CLAUDE.md`, `GEMINI.md`) cover the essentials:

```markdown
This project has an OCaml toplevel you can reach with `neotop`. Try code
with `neotop eval 'CODE'`, get a type without running anything with
`neotop type 'EXPR'`, read docs with `neotop doc NAME`, and load a file
you edited with `neotop load FILE`. Pass `--timeout 30` when the code
might not end. `neotop --help` has the details.
```

An MCP server over the same commands is planned.
