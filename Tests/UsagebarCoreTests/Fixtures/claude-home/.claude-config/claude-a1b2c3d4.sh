#!/bin/bash
# Starts the Claude CLI on "a1b2c3d4"
export CLAUDE_CONFIG_DIR='/Users/test/.claude-config/claude-a1b2c3d4'
exec claude "$@"
