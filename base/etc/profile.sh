# Sourced by every bash in the sandbox (via BASH_ENV, /etc/profile.d, .bashrc).
# Keep it fast and side-effect free: no output, no completions, no network.
export HERMES_HOME="${HERMES_HOME:-/home/agent/.hermes}"
export SIGNAL_HTTP_URL="${SIGNAL_HTTP_URL:-http://127.0.0.1:8080}"

# Credential fix-ups computed at startup by hermes-cred-resolve: unsets proxy
# sentinels for providers the host did not actually bind, so Hermes's provider
# auto-detection doesn't route to a provider with a fake key.
# In container mode the outer (admin) shell must not source anything from the
# volume the agent can write, so it only reads the container-local path.
if [ -n "${HS_CRED_ENV:-}" ]; then _hs_cred="$HS_CRED_ENV"
elif [ "$(cat /etc/hermes-signal/isolation 2>/dev/null)" != containers ]; then _hs_cred="$HERMES_HOME/credential-auth.env"
else _hs_cred=; fi
[ -n "$_hs_cred" ] && [ -f "$_hs_cred" ] && . "$_hs_cred"
unset _hs_cred

alias hs='hermes-signal'
alias hsctl='supervisorctl -c /etc/hermes-signal/supervisord.conf'
