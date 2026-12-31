#!/usr/bin/env node
// Configures both Claude Code (~/.claude/settings.json) and the Antigravity CLI
// (~/.gemini/antigravity-cli/settings.json) to feed the tmux status pills via
// shared/configs/tmux/{claude,agy}-statusline-hook.mjs, plus Claude Code's
// agent-state.sh hooks for the blocked/working/done tab dots. Also turns off
// agy's telemetry, which has no environment variable; the other command-line
// tools are in config.fish.
//
// Neither file is a managed symlink because each app stores user/machine-local
// settings (model, theme, permissions) there; keys are merged in place via
// shared/lib/json-file.mjs. Run standalone or from bootstrap/update AFTER
// mise dotfiles so the ~/.config/tmux symlink already resolves.
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { sameFlatObject, updateJsonFile } from './json-file.mjs';

const CLAUDE_STATUS_LINE = {
    type: 'command',
    command: '~/.config/tmux/claude-statusline-hook.mjs',
    refreshInterval: 60,
};

const AGENT_STATE = '~/.config/tmux/agent-state.sh';
// event -> [matcher, state, async?]. "blocked" means the agent is waiting on
// you: a permission prompt, an MCP elicitation, or an AskUserQuestion;
// PostToolUse flips it back once you answer. idle_prompt only settles a turn
// that Esc interrupted, since Stop never fires for one (see agent-state.sh).
// Hot / fire-and-forget hooks run async so PostToolUse never stalls Claude's
// tool loop; PreToolUse (rare human prompt) and SessionEnd (exit cleanup) stay
// synchronous so transitions stay ordered and clear finishes before exit.
const AGENT_HOOKS = {
    // Not "compact": auto-compaction can land mid-turn, and clearing there
    // would blank a working agent until its next tool call.
    SessionStart: [['startup|resume|clear', 'clear', true]],
    UserPromptSubmit: [[null, 'working', true]],
    PreToolUse: [['AskUserQuestion', 'blocked', false]],
    PostToolUse: [[null, 'working', true]],
    PostToolUseFailure: [[null, 'working', true]],
    Notification: [
        ['permission_prompt|elicitation_dialog|elicitation_url_dialog|agent_needs_input', 'blocked', true],
        ['idle_prompt', 'settle', true],
    ],
    Stop: [[null, 'done', true]],
    StopFailure: [[null, 'done', true]],
    SessionEnd: [[null, 'clear', false]],
};
const ours = hook => typeof hook?.command === 'string' && hook.command.startsWith(`${AGENT_STATE} `);

// The user's own hooks are left alone. Ours are recognised by command path,
// stripped from every event (so one dropped from AGENT_HOOKS is cleaned up
// too) and re-appended; returns whether that changed anything, so a re-run is
// not a write.
export function mergeAgentHooks(config) {
    const before = JSON.stringify(config.hooks ?? null);
    const hooks = config.hooks && typeof config.hooks === 'object' && !Array.isArray(config.hooks)
        ? config.hooks : {};
    for (const [event, groups] of Object.entries(hooks)) {
        if (!Array.isArray(groups)) continue;
        const kept = groups
            .map(group => Array.isArray(group?.hooks) ? { ...group, hooks: group.hooks.filter(hook => !ours(hook)) } : group)
            .filter(group => !Array.isArray(group?.hooks) || group.hooks.length);
        if (kept.length) hooks[event] = kept;
        else delete hooks[event];
    }
    for (const [event, entries] of Object.entries(AGENT_HOOKS)) {
        hooks[event] = [...(hooks[event] ?? []), ...entries.map(([matcher, state, isAsync]) => ({
            ...(matcher ? { matcher } : {}),
            hooks: [{ type: 'command', command: `${AGENT_STATE} ${state}`, ...(isAsync ? { async: true } : {}) }],
        }))];
    }
    config.hooks = hooks;
    return JSON.stringify(hooks) !== before;
}

export function configureStatusLine({
    home = process.env.HOME,
    file = path.join(home, '.claude/settings.json'),
    log = console.log,
} = {}) {
    const changed = updateJsonFile(file, config => {
        const hooksChanged = mergeAgentHooks(config);
        if (sameFlatObject(config.statusLine, CLAUDE_STATUS_LINE)) return hooksChanged;
        config.statusLine = CLAUDE_STATUS_LINE;
        return true;
    });
    log(`OK Claude Code statusLine and agent-state hooks ${changed ? 'configured' : 'already configured'} (${file}).`);
    return changed;
}

// The command is an absolute path, not ~/...: agy rewrites a ~ path to an
// absolute one itself, which would read as a change on every bootstrap.
// `enabled` is written for the same reason — agy adds it when it saves.
export function configureAgyStatusLine({
    home = process.env.HOME,
    file = path.join(home, '.gemini/antigravity-cli/settings.json'),
    log = console.log,
} = {}) {
    const statusLine = {
        type: 'command',
        command: path.join(home, '.config/tmux/agy-statusline-hook.mjs'),
        enabled: true,
    };
    const changed = updateJsonFile(file, config => {
        if (sameFlatObject(config.statusLine, statusLine) && config.enableTelemetry === false) return false;
        config.statusLine = statusLine;
        config.enableTelemetry = false;
        return true;
    });
    log(`OK Antigravity CLI statusLine and telemetry opt-out ${changed ? 'configured' : 'already configured'} (${file}).`);
    return changed;
}

export function configureAgentStatusLines(options = {}) {
    configureStatusLine(options);
    configureAgyStatusLine(options);
}

const filename = fileURLToPath(import.meta.url);
if (process.argv[1] && fs.realpathSync(process.argv[1]) === filename) {
    try {
        configureAgentStatusLines();
    } catch (error) {
        console.error(`ERR Failed to update agent statusLine settings: ${error.message}`);
        process.exitCode = 1;
    }
}
