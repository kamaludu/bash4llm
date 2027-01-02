#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# =============================================================================
# Bash4LLM⁺ — Bash-first wrapper for the LLM
# File: extras/docs/bash4llm-completion.sh
# Component: Native Shell Autocompletion Module
# Copyright (C) 2026 Cristian Evangelisti
# License: GPL-3.0-or-later
# Repository: https://github.com/kamaludu/bash4llm
# Contact: opensource@cevangel.anonaddy.me
# =============================================================================
# Requirements: bash 4.0+
# Security Constraints: No eval, no system /tmp, no side effects
# =============================================================================

_bash4llm_completions() {
    local IFS=$' \t\n'
    local cur="" prev="" cword=0
    local -a words=()

    # Standard completion initialization with Bash 4.0+ safe native fallback
    if declare -F _init_completion >/dev/null 2>&1; then
        _init_completion -n =: || return 0
    else
        words=("${COMP_WORDS[@]}")
        cword="${COMP_CWORD:-0}"
        if [[ ! "$cword" =~ ^[0-9]+$ ]]; then
            return 0
        fi
        cur="${words[cword]:-}"
        if (( cword > 0 )); then
            prev="${words[cword-1]:-}"
        else
            prev=""
        fi
    fi

    # Static list of all CLI options accepted by bash4llm Core
    # Note: --test is a neutral placeholder reserved for future use (rc=15).
    local -a opts=(
        --no-color
        --init-thread
        --delete-thread
        --rename-thread
        --title
        --refresh-models
        --refresh-model
        --list-models
        --list-model
        --list-providers
        --list-provider
        --list-providers-raw
        --list-provider-raw
        --list-models-raw
        --list-model-raw
        --set-default
        -m
        --model
        -f
        --json-input
        --template
        --batch
        --thread
        --thread-window
        --system
        --ture
        --temperature
        --max
        --debug
        --save
        --nosave
        --out
        --threshold
        --dry-run
        --quiet
        --stream
        --no-stream
        --json
        --pretty
        --text
        --raw
        --chat
        --tui
        --gui
        --webapp
        --show-config
        --diagnostics
        --diagnostic
        --test
        --provider
        --providers
        --install-extras
        --install-extra
        --vault
        --auth
        --authentication
        --version
        -h
        --help
        --man
        --man-it
        --bootstrap-only
        --validate-sml
        --validate-regex
        --sanitize
        --json-diagnostics
        --check-config
        --explain-error
        --print-config-dir
        --print-provider-file
        --print-model-file
    )

    # Scan prior tokens (argument-aware) for active --provider, '--', and '--auth'.
    # Core does NOT support --provider=<val>; only space-separated syntax is valid.
    # Core breaks option parsing on --auth/--authentication and forwards remaining tokens.
    local active_provider="" after_dd=0 in_auth=0 auth_start=0 tok="" nxt="" i=1
    for ((i = 1; i < cword; i++)); do
        tok="${words[i]:-}"
        case "$tok" in
            --)
                after_dd=1
                break
                ;;
            --auth|--authentication)
                in_auth=1
                auth_start=$i
                break
                ;;
            --provider|--providers)
                if (( i + 1 < cword )); then
                    nxt="${words[i+1]:-}"
                    if [ -n "$nxt" ] && [[ "$nxt" != -* ]]; then
                        if [ "$nxt" != "list" ] && [[ "$nxt" =~ ^((builtin|vendor|local):)?[a-zA-Z0-9_][a-zA-Z0-9_-]*$ ]]; then
                            active_provider="$nxt"
                        else
                            active_provider=""
                        fi
                        i=$((i + 1))
                    fi
                fi
                ;;
            --thread-window|--install-extras|--install-extra)
                if (( i + 1 < cword )); then
                    nxt="${words[i+1]:-}"
                    if [ -n "$nxt" ] && [[ "$nxt" != -* ]]; then
                        i=$((i + 1))
                    fi
                fi
                ;;
            --delete-thread|--rename-thread|--title|--set-default|-m|--model|-f|--json-input|--template|--batch|--thread|--system|--ture|--temperature|--max|--out|--threshold|--validate-regex|--explain-error|--print-model-file)
                i=$((i + 1))
                ;;
        esac
    done

    # After '--', only positional file completion is valid
    if (( after_dd == 1 )); then
        if declare -F _filedir >/dev/null 2>&1; then
            _filedir
        else
            mapfile -t COMPREPLY < <(compgen -f -- "$cur")
            if type compopt >/dev/null 2>&1; then
                compopt -o filenames 2>/dev/null || true
            fi
        fi
        return 0
    fi

    # Contextual completion strictly for tokens forwarded after --auth / --authentication
    if (( in_auth == 1 )); then
        local auth_top="status list-backends oauth wizard defaults login exchange revoke list-profiles describe self-check --help --version"
        local auth_oauth_cmds="wizard defaults login exchange revoke list-profiles describe self-check --help --version --json-diagnostics --quiet --ack-ephemeral-policy"
        local auth_profiles_all="openrouter-pkce huggingface-pkce huggingface-device openrouter-wif huggingface-tp generic-rfc8693 generic-rfc7523"
        local auth_profiles_login="openrouter-pkce huggingface-pkce huggingface-device"
        local auth_profiles_exchange="openrouter-wif huggingface-tp generic-rfc8693 generic-rfc7523"
        local auth_profiles_revoke="huggingface-pkce huggingface-device huggingface-tp"
        local auth_cmd_idx=$((auth_start + 1))
        local auth_cmd="" auth_sub=""

        if (( cword == auth_cmd_idx )); then
            mapfile -t COMPREPLY < <(compgen -W "$auth_top" -- "$cur")
            return 0
        fi

        auth_cmd="${words[auth_cmd_idx]:-}"
        if [ "$auth_cmd" = "oauth" ]; then
            auth_cmd_idx=$((auth_cmd_idx + 1))
            while (( auth_cmd_idx < cword )); do
                case "${words[auth_cmd_idx]:-}" in
                    --json-diagnostics|--quiet|--ack-ephemeral-policy)
                        auth_cmd_idx=$((auth_cmd_idx + 1))
                        ;;
                    *)
                        break
                        ;;
                esac
            done
            if (( cword == auth_cmd_idx )); then
                mapfile -t COMPREPLY < <(compgen -W "$auth_oauth_cmds" -- "$cur")
                return 0
            fi
            auth_cmd="${words[auth_cmd_idx]:-}"
        fi

        # Value completions for flags inside auth commands
        case "$prev" in
            --profile)
                case "$auth_cmd" in
                    login)    mapfile -t COMPREPLY < <(compgen -W "$auth_profiles_login" -- "$cur") ;;
                    exchange) mapfile -t COMPREPLY < <(compgen -W "$auth_profiles_exchange" -- "$cur") ;;
                    revoke)   mapfile -t COMPREPLY < <(compgen -W "$auth_profiles_revoke" -- "$cur") ;;
                    *)        mapfile -t COMPREPLY < <(compgen -W "$auth_profiles_all" -- "$cur") ;;
                esac
                return 0
                ;;
            --flow)
                mapfile -t COMPREPLY < <(compgen -W "headless loopback device" -- "$cur")
                return 0
                ;;
            --emit-mode)
                mapfile -t COMPREPLY < <(compgen -W "tty-summary out-file stdout-raw stdout-nul" -- "$cur")
                return 0
                ;;
            --expiration)
                mapfile -t COMPREPLY < <(compgen -W "1-hour 1-day 7-days 30-days 90-days 180-days" -- "$cur")
                return 0
                ;;
            --token-type-hint)
                mapfile -t COMPREPLY < <(compgen -W "access_token refresh_token" -- "$cur")
                return 0
                ;;
            --tmpdir|--bash4llm-dir)
                if declare -F _filedir >/dev/null 2>&1; then
                    _filedir -d
                else
                    mapfile -t COMPREPLY < <(compgen -d -- "$cur")
                    if type compopt >/dev/null 2>&1; then
                        compopt -o filenames 2>/dev/null || true
                    fi
                fi
                return 0
                ;;
            --out-file|--subject-token-file|--token-file)
                if declare -F _filedir >/dev/null 2>&1; then
                    _filedir
                else
                    mapfile -t COMPREPLY < <(compgen -f -- "$cur")
                    if type compopt >/dev/null 2>&1; then
                        compopt -o filenames 2>/dev/null || true
                    fi
                fi
                return 0
                ;;
            --client-id|--scope|--redirect-uri|--timeout|--max-wait|--limit-usd|--subject-token-type|--audience|--resource|--token-url)
                return 0
                ;;
        esac

        case "$auth_cmd" in
            status)
                return 0
                ;;
            list-backends)
                mapfile -t COMPREPLY < <(compgen -W "--json" -- "$cur")
                return 0
                ;;
            list-profiles)
                mapfile -t COMPREPLY < <(compgen -W "--json --verbose -v --help" -- "$cur")
                return 0
                ;;
            describe)
                if (( cword == auth_cmd_idx + 1 )) && [[ "$cur" != -* ]]; then
                    mapfile -t COMPREPLY < <(compgen -W "$auth_profiles_all" -- "$cur")
                else
                    mapfile -t COMPREPLY < <(compgen -W "--json --help" -- "$cur")
                fi
                return 0
                ;;
            self-check)
                mapfile -t COMPREPLY < <(compgen -W "--json --tmpdir --bash4llm-dir --help" -- "$cur")
                return 0
                ;;
            wizard)
                mapfile -t COMPREPLY < <(compgen -W "--tmpdir --bash4llm-dir --help" -- "$cur")
                return 0
                ;;
            defaults)
                if (( cword == auth_cmd_idx + 1 )); then
                    mapfile -t COMPREPLY < <(compgen -W "show clear --help" -- "$cur")
                else
                    auth_sub="${words[auth_cmd_idx + 1]:-}"
                    case "$auth_sub" in
                        show)  mapfile -t COMPREPLY < <(compgen -W "--json --tmpdir --bash4llm-dir --help" -- "$cur") ;;
                        clear) mapfile -t COMPREPLY < <(compgen -W "--profile --tmpdir --bash4llm-dir --help" -- "$cur") ;;
                    esac
                fi
                return 0
                ;;
            login)
                mapfile -t COMPREPLY < <(compgen -W "--profile --flow --client-id --scope --redirect-uri --timeout --max-wait --open-browser --limit-usd --expiration --save-defaults --emit-mode --out-file --out-auto --tmpdir --bash4llm-dir --help" -- "$cur")
                return 0
                ;;
            exchange)
                mapfile -t COMPREPLY < <(compgen -W "--profile --subject-token-file --subject-token-type --client-id --scope --audience --strict-aud --resource --token-url --allow-custom-endpoint --allow-insecure-loopback-test --timeout --emit-mode --out-file --out-auto --tmpdir --bash4llm-dir --help" -- "$cur")
                return 0
                ;;
            revoke)
                mapfile -t COMPREPLY < <(compgen -W "--profile --token-file --token-type-hint --client-id --timeout --tmpdir --bash4llm-dir --help" -- "$cur")
                return 0
                ;;
        esac
        return 0
    fi

    # Contextual completion based on the previous option
    local b4l_cmd="" raw_out="" line="" prev2=""
    local -a clean_items=()

    case "$prev" in
        =)
            # Plain Bash fallback when COMP_WORDBREAKS splits '--opt=val' (no _init_completion)
            if (( cword >= 2 )); then
                prev2="${words[cword-2]:-}"
                case "$prev2" in
                    --print-model-file)
                        b4l_cmd="$(type -P bash4llm 2>/dev/null || true)"
                        if [ -z "$b4l_cmd" ] && [ -n "${words[0]:-}" ]; then
                            case "${words[0]}" in
                                bash4llm|*/bash4llm)
                                    if [ -f "${words[0]}" ] && [ -x "${words[0]}" ] && [ ! -L "${words[0]}" ]; then
                                        b4l_cmd="${words[0]}"
                                    fi
                                    ;;
                            esac
                        fi
                        if [ -n "$b4l_cmd" ]; then
                            raw_out="$(
                                DRY_RUN=1 BASH4LLM_VAULT_ENABLED=0 BASH4LLM_SKIP_NETWORK=1 \
                                DEBUG=0 QUIET=1 JSON_DIAGNOSTICS=0 VALIDATE_SML=0 VALIDATE_REGEX="" \
                                "$b4l_cmd" --dry-run --list-providers-raw </dev/null 2>/dev/null || true
                            )"
                            while IFS= read -r line; do
                                line="${line%$'\r'}"
                                if [ "$line" != "list" ] && [[ "$line" =~ ^[a-zA-Z0-9_][a-zA-Z0-9_-]*$ ]]; then
                                    clean_items+=("$line")
                                fi
                            done <<< "$raw_out"
                        fi
                        if [ "${#clean_items[@]}" -eq 0 ]; then
                            clean_items=("groq")
                        fi
                        mapfile -t COMPREPLY < <(compgen -W "${clean_items[*]}" -- "$cur")
                        return 0
                        ;;
                    --install-extras|--install-extra)
                        mapfile -t COMPREPLY < <(compgen -d -- "$cur")
                        if type compopt >/dev/null 2>&1; then
                            compopt -o filenames 2>/dev/null || true
                        fi
                        return 0
                        ;;
                esac
            fi
            ;;
        --provider|--providers|--print-model-file)
            if [[ "$prev" != "--print-model-file" && "$cur" == -* ]]; then
                mapfile -t COMPREPLY < <(compgen -W "${opts[*]}" -- "$cur")
                return 0
            fi
            b4l_cmd="$(type -P bash4llm 2>/dev/null || true)"
            if [ -z "$b4l_cmd" ] && [ -n "${words[0]:-}" ]; then
                case "${words[0]}" in
                    bash4llm|*/bash4llm)
                        if [ -f "${words[0]}" ] && [ -x "${words[0]}" ] && [ ! -L "${words[0]}" ]; then
                            b4l_cmd="${words[0]}"
                        fi
                        ;;
                esac
            fi
            if [ -n "$b4l_cmd" ]; then
                raw_out="$(
                    DRY_RUN=1 BASH4LLM_VAULT_ENABLED=0 BASH4LLM_SKIP_NETWORK=1 \
                    DEBUG=0 QUIET=1 JSON_DIAGNOSTICS=0 VALIDATE_SML=0 VALIDATE_REGEX="" \
                    "$b4l_cmd" --dry-run --list-providers-raw </dev/null 2>/dev/null || true
                )"
                while IFS= read -r line; do
                    line="${line%$'\r'}"
                    if [ "$line" != "list" ] && [[ "$line" =~ ^[a-zA-Z0-9_][a-zA-Z0-9_-]*$ ]]; then
                        clean_items+=("$line")
                    fi
                done <<< "$raw_out"
            fi
            if [ "${#clean_items[@]}" -eq 0 ]; then
                clean_items=("groq")
            fi
            mapfile -t COMPREPLY < <(compgen -W "${clean_items[*]}" -- "$cur")
            return 0
            ;;
        -m|--model|--set-default)
            b4l_cmd="$(type -P bash4llm 2>/dev/null || true)"
            if [ -z "$b4l_cmd" ] && [ -n "${words[0]:-}" ]; then
                case "${words[0]}" in
                    bash4llm|*/bash4llm)
                        if [ -f "${words[0]}" ] && [ -x "${words[0]}" ] && [ ! -L "${words[0]}" ]; then
                            b4l_cmd="${words[0]}"
                        fi
                        ;;
                esac
            fi
            if [ -n "$b4l_cmd" ]; then
                if [ -n "$active_provider" ]; then
                    raw_out="$(
                        DRY_RUN=1 BASH4LLM_VAULT_ENABLED=0 BASH4LLM_SKIP_NETWORK=1 \
                        DEBUG=0 QUIET=1 JSON_DIAGNOSTICS=0 VALIDATE_SML=0 VALIDATE_REGEX="" \
                        "$b4l_cmd" --dry-run --provider "$active_provider" --list-models-raw </dev/null 2>/dev/null || true
                    )"
                else
                    raw_out="$(
                        DRY_RUN=1 BASH4LLM_VAULT_ENABLED=0 BASH4LLM_SKIP_NETWORK=1 \
                        DEBUG=0 QUIET=1 JSON_DIAGNOSTICS=0 VALIDATE_SML=0 VALIDATE_REGEX="" \
                        "$b4l_cmd" --dry-run --list-models-raw </dev/null 2>/dev/null || true
                    )"
                fi
                while IFS= read -r line; do
                    line="${line%$'\r'}"
                    if [[ "$line" != -* && "$line" =~ ^[a-zA-Z0-9._/:+@=-]+$ ]]; then
                        clean_items+=("$line")
                    fi
                done <<< "$raw_out"
            fi
            if [ "${#clean_items[@]}" -gt 0 ]; then
                mapfile -t COMPREPLY < <(compgen -W "${clean_items[*]}" -- "$cur")
                if declare -F __ltrim_colon_completions >/dev/null 2>&1; then
                    __ltrim_colon_completions "$cur"
                fi
            fi
            return 0
            ;;
        --explain-error)
            local error_codes="10 11 12 13 14 15 16 17 BASH4LLM_ERR_NO_API_KEY BASH4LLM_ERR_BAD_MODEL BASH4LLM_ERR_CURL_FAILED BASH4LLM_ERR_PARSE BASH4LLM_ERR_NO_PROMPT BASH4LLM_ERR_TMP BASH4LLM_ERR_API BASH4LLM_ERR_SEC"
            mapfile -t COMPREPLY < <(compgen -W "$error_codes" -- "$cur")
            return 0
            ;;
        --template)
            local tmpl_dir="${BASH4LLM_TEMPLATES_DIR:-}" cfg_dir="" f="" bn=""
            if [ -z "$tmpl_dir" ]; then
                b4l_cmd="$(type -P bash4llm 2>/dev/null || true)"
                if [ -z "$b4l_cmd" ] && [ -n "${words[0]:-}" ]; then
                    case "${words[0]}" in
                        bash4llm|*/bash4llm)
                            if [ -f "${words[0]}" ] && [ -x "${words[0]}" ] && [ ! -L "${words[0]}" ]; then
                                b4l_cmd="${words[0]}"
                            fi
                            ;;
                    esac
                fi
                if [ -n "$b4l_cmd" ]; then
                    cfg_dir="$(
                        DRY_RUN=1 BASH4LLM_VAULT_ENABLED=0 BASH4LLM_SKIP_NETWORK=1 \
                        DEBUG=0 QUIET=1 JSON_DIAGNOSTICS=0 VALIDATE_SML=0 VALIDATE_REGEX="" \
                        "$b4l_cmd" --dry-run --print-config-dir </dev/null 2>/dev/null || true
                    )"
                    cfg_dir="${cfg_dir%$'\r'}"
                    cfg_dir="${cfg_dir%/}"
                    if [ -n "$cfg_dir" ] && [ "$cfg_dir" != "/" ]; then
                        tmpl_dir="$(dirname -- "$cfg_dir")/templates"
                    fi
                fi
            fi
            tmpl_dir="${tmpl_dir%/}"
            if [ -n "$tmpl_dir" ] && [ ! -L "$tmpl_dir" ] && [ -d "$tmpl_dir" ] && [ -r "$tmpl_dir" ]; then
                COMPREPLY=()
                for f in "${tmpl_dir}/"*; do
                    [ ! -L "$f" ] && [ -f "$f" ] || continue
                    bn="${f##*/}"
                    case "$bn" in
                        .*|*$'\n'*|*$'\r'*) continue ;;
                        "$cur"*) COMPREPLY+=("$bn") ;;
                    esac
                done
            fi
            return 0
            ;;
        --install-extras|--install-extra)
            if [[ "$cur" == -* ]]; then
                mapfile -t COMPREPLY < <(compgen -W "${opts[*]}" -- "$cur")
                return 0
            fi
            if declare -F _filedir >/dev/null 2>&1; then
                _filedir -d
            else
                mapfile -t COMPREPLY < <(compgen -d -- "$cur")
                if type compopt >/dev/null 2>&1; then
                    compopt -o filenames 2>/dev/null || true
                fi
            fi
            return 0
            ;;
        --thread-window)
            if [[ "$cur" == -* ]]; then
                mapfile -t COMPREPLY < <(compgen -W "${opts[*]}" -- "$cur")
            fi
            return 0
            ;;
        -f|--batch|--out)
            if declare -F _filedir >/dev/null 2>&1; then
                _filedir
            else
                mapfile -t COMPREPLY < <(compgen -f -- "$cur")
                if type compopt >/dev/null 2>&1; then
                    compopt -o filenames 2>/dev/null || true
                fi
            fi
            return 0
            ;;
        --thread|--delete-thread|--rename-thread|--title|--system|--json-input|--temperature|--ture|--max|--threshold|--validate-regex|--man|--man-it)
            return 0
            ;;
    esac

    # Handle '=' option forms supported by Core:
    # --print-model-file=<provider>, --install-extras=<dir>, --install-extra=<dir>
    if [[ "$cur" == --*=* ]]; then
        local opt="${cur%%=*}"
        local val="${cur#*=}"
        local m=""
        local -a matches=()
        case "$opt" in
            --print-model-file)
                b4l_cmd="$(type -P bash4llm 2>/dev/null || true)"
                if [ -z "$b4l_cmd" ] && [ -n "${words[0]:-}" ]; then
                    case "${words[0]}" in
                        bash4llm|*/bash4llm)
                            if [ -f "${words[0]}" ] && [ -x "${words[0]}" ] && [ ! -L "${words[0]}" ]; then
                                b4l_cmd="${words[0]}"
                            fi
                            ;;
                    esac
                fi
                if [ -n "$b4l_cmd" ]; then
                    raw_out="$(
                        DRY_RUN=1 BASH4LLM_VAULT_ENABLED=0 BASH4LLM_SKIP_NETWORK=1 \
                        DEBUG=0 QUIET=1 JSON_DIAGNOSTICS=0 VALIDATE_SML=0 VALIDATE_REGEX="" \
                        "$b4l_cmd" --dry-run --list-providers-raw </dev/null 2>/dev/null || true
                    )"
                    while IFS= read -r line; do
                                line="${line%$'\r'}"
                                if [ "$line" != "list" ] && [[ "$line" =~ ^[a-zA-Z0-9_][a-zA-Z0-9_-]*$ ]]; then
                                    clean_items+=("$line")
                                fi
                            done <<< "$raw_out"
                fi
                if [ "${#clean_items[@]}" -eq 0 ]; then
                    clean_items=("groq")
                fi
                mapfile -t matches < <(compgen -W "${clean_items[*]}" -- "$val")
                COMPREPLY=()
                for m in ${matches[@]+"${matches[@]}"}; do
                    COMPREPLY+=("${opt}=${m}")
                done
                return 0
                ;;
            --install-extras|--install-extra)
                mapfile -t matches < <(compgen -d -- "$val")
                COMPREPLY=()
                for m in ${matches[@]+"${matches[@]}"}; do
                    COMPREPLY+=("${opt}=${m}")
                done
                if type compopt >/dev/null 2>&1; then
                    compopt -o filenames 2>/dev/null || true
                fi
                return 0
                ;;
        esac
    fi

    # Option completion when typing flags starting with '-' or '--'
    if [[ "$cur" == -* ]]; then
        mapfile -t COMPREPLY < <(compgen -W "${opts[*]}" -- "$cur")
        return 0
    fi

    # Fallback file completion for positional arguments
    if declare -F _filedir >/dev/null 2>&1; then
        _filedir
    else
        mapfile -t COMPREPLY < <(compgen -f -- "$cur")
        if type compopt >/dev/null 2>&1; then
            compopt -o filenames 2>/dev/null || true
        fi
    fi
}

# Register completion function strictly for the bash4llm command
if type complete >/dev/null 2>&1; then
    complete -F _bash4llm_completions bash4llm
fi
