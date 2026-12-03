# Context profile verification

Tested with Claude Code 2.1.332 and Codex CLI 0.166.0 in a temporary Git repo, fake HOME and a second worktree. The fixture installed a local plugin with one skill in each harness. Claude also had one standalone skill and two stdio servers with two tools each. One server was registered under the literal name `claude.ai Gmail` to test name handling with no hosted account. Codex had a standalone skill and one stdio server with two tools. The profile disabled the plugin and MCP registrations in each harness, plus the standalone Claude skill.

| Measured startup surface | Before | After | After, fresh worktree |
|---|---:|---:|---:|
| Claude init tools, all | 28 | 24 | 24 |
| Claude init MCP tools | 4 | 0 | 0 |
| Claude init MCP servers | 2 | 0 | 0 |
| Claude init skills | 21 | 19 | 19 |
| Claude init plugins | 5 | 4 | 4 |
| Claude init catalog, approx. tokens | 195 | 144 | 144 |
| Codex MCP tools | 2 | 0 | 0 |
| Codex registered MCP servers | 1 | 1 | 1 |
| Codex enabled MCP servers | 1 | 0 | 0 |
| Codex enabled fixture plugins | 1 | 0 | 0 |
| Codex skill entries sent to the model | 6 | 5 | 5 |
| Codex MCP and skill catalog, approx. tokens | 446 | 418 | 418 |

Claude counts came from the `system/init` event in `claude -p hi --output-format stream-json --verbose --max-turns 1 --no-session-persistence`. The token estimate is the character count of the init names, separated by newlines, divided by four and rounded up. Codex MCP names came from app-server `mcpServerStatus/list` scoped to a fresh thread. The disabled server name stays visible in status without tools. Skill counts and estimates came from the skill entries in the `codex exec --json hi` prompt captured by a local mock model endpoint. The combined Codex estimate adds the rounded MCP name estimate to the rounded skill entry estimate. These are catalog comparisons, not billed tokens or a measurement of the full T3 session. They omit server instructions and other parts of the system prompt.

## Claude

- With only project `deniedMcpServers`, the `claude.ai Gmail` fixture disappeared from `mcp_servers` and its two tools disappeared from `tools`. The same worked for an ordinary user-scope MCP name.
- With only project `permissions.deny: ["mcp__claude_ai_Gmail__*"]`, the same two tools disappeared, but the server stayed connected. The tool deny is a fallback for hosted connectors. No signed-in claude.ai connector was tested.
- In the combined profile, project `enabledPlugins` removed the fixture plugin and its skill, and `skillOverrides` removed the standalone skill from the init catalog.

## Codex

- In a trusted project, `mcp_servers.<id>.enabled = false` and `plugins."<id>".enabled = false` disabled the fixture entries. The committed settings also took effect in a fresh worktree with the same project trust.
- An `enabled = false` override for a server absent from user config made startup fail with `invalid transport`. The helper pairs the disable with a non-running stdio command or loopback URL, depending on the registered transport. Codex accepted the disabled entry in a clean home. The same ID must use the same transport type on each machine.
- A project `[[skills.config]]` rule with either the exact name or absolute path was visible in `config/read`, but both variants left the targeted user skill in `skills/list` and in the captured model prompt. The project array also replaced the entire user-level `skills.config` array. The helper leaves that setting alone.

References: [Claude Code settings](https://code.claude.com/docs/en/settings), [Claude Code context behavior](https://code.claude.com/docs/en/how-claude-code-works), [Codex config reference](https://developers.openai.com/codex/config-reference).
