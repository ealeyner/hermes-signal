# Sourced by every bash in the sandbox and its containers (via BASH_ENV,
# /etc/profile.d, .bashrc). Keep it fast and side-effect free: no output, no
# completions, no network.
export HERMES_HOME="${HERMES_HOME:-/home/agent/.hermes}"
export SIGNAL_HTTP_URL="${SIGNAL_HTTP_URL:-http://signal:8080}"

alias hs='hermes-signal'
