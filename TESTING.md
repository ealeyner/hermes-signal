# Finishing and testing hermes-signal (handoff)

Status when this left the original amd64 cloud sandbox:
- base and kit build on amd64, and the kit validates with `docker/sandbox-kit:3`;
- simulated-sandbox integration tests pass (see README → Verified).

Since then: the arm64 base builds and passes `scripts/smoke.sh` on an Apple Silicon Mac (see AUDIT.md). Publishing is automated by `.github/workflows/publish.yml`, which runs the same smoke test on amd64 and arm64 before pushing.

**Not yet done:**
1. ~~Building and running on arm64~~ (done locally; CI repeats it).
2. Setting up the Docker Hub secrets so the workflow publishes (README → Automatic updates).
3. A real sandbox on the published *seeded* image, and `sbx --cloud run`. (A local `sbx create` on an unseeded build passed; see AUDIT.md.)
4. Linking a real phone.
5. A real `hermes update` across versions.

## 0. Get the files onto the Mac
```bash
# from the Mac, out of the cloud sandbox (cp drops +x bits; the Dockerfile's COPY --chmod fixes that)
sbx --cloud cp <sandbox-name>:/home/agent/workspace/hermes-signal ./hermes-signal
# or push to a git repo from the sandbox and clone it
```

## 1. Build and push (Mac, Docker Desktop)
```bash
docker login                      # Docker Hub; add `docker login dhi.io` only if switching BASE_IMAGE
NS=<your-dockerhub-namespace>

# Pin the base you're testing against
docker buildx imagetools inspect docker.io/sbx/shell:latest   # note the index digest

docker buildx build base/ --platform linux/amd64,linux/arm64 \
  --build-arg BASE_IMAGE=docker.io/sbx/shell@sha256:<digest> \
  -t docker.io/$NS/hermes-signal-base:1.0.0 --push
```
- **Expect arm64 to build natively and fast.** amd64 runs under QEMU and is slower: the `signal-cli --version` step starts a JVM.
- **If the arm64 build fails at `sha256sum -c` or "libsignal version mismatch":** the exquo artifact or the pinned versions changed. Recheck `LIBSIGNAL_*`.

Then set `args.base.default` in `kit/hermes-signal.yaml` to `docker.io/$NS/hermes-signal-base:1.0.0` and build the kit:
```bash
docker buildx build kit/ -f kit/hermes-signal.yaml \
  --platform linux/amd64,linux/arm64 -t docker.io/$NS/hermes-signal:1.0.0 --push
```
Both repos must be **public** for the web console. Make them public on Hub after the first push.

## 2. arm64 smoke test without sbx (fast; isolates the native library)
```bash
docker run --rm -it --platform linux/arm64 --entrypoint bash docker.io/$NS/hermes-signal-base:1.0.0 -c \
  'uname -m; java -version 2>&1 | head -1; ls -ld /tmp; timeout 40 signal-cli-run link -n arm-test'
```
**Pass:**
- `aarch64` and Java 25;
- `/tmp` is `drwxrwxrwt`;
- it prints a `sgnl://linkdevice?...` line. That proves the aarch64 `libsignal_jni` loads and Signal is reachable.

Ctrl-C after the URI; you don't need to scan it.

**Fail:** `UnsatisfiedLinkError` or `no signal_jni` means the JNI library wasn't picked up. Check `unzip -l /opt/signal-cli/lib/libsignal-client-*.jar | grep aarch64`.

## 3. Local sandbox on the Mac (arm64, real sbx)
```bash
sbx secret set anthropic            # or openai; openrouter as a custom secret
sbx run --name hs-local docker.io/$NS/hermes-signal:1.0.0 \
  --kit-arg hermes-signal.skillsRepo=https://github.com/mcavage/skills
#   or from source: sbx run --name hs-local ./kit
```
Watch the create output:
- **Install rows:** "Make the ~/.hermes volume agent-owned", "Install Hermes into ~/.hermes" (several minutes) and "Clone skillsRepo" should all show ✓.
- **If one shows ✗:** use `sbx exec hs-local cat /var/log/sbx-kits/hermes-signal/install-<n>.log`.

Then inside the sandbox (or `sbx exec -it hs-local bash`):
```bash
hermes-signal doctor        # all ok except the Signal rows before linking
hermes --version
hermes skills list | grep -c external      # 27
cat /var/log/sbx-kit-startup.log           # both startup hooks "ok"
```
**Key checks only a real sandbox can answer:**
- **The gateway has proxy env:** the `doctor` row "gateway process has HTTPS_PROXY" must be **ok**. If it fails, the startup hook doesn't get proxy vars, and model calls from the gateway will 401.
- **Credentials:** `cat ~/.hermes/credential-auth.env` should unset only the providers you *didn't* bind.
- **A model call works:** run `hermes chat --oneshot --query "say hi"`.

## 4. Link Signal (either sandbox)
```bash
hermes-signal link +1<your-number>     # phone: Settings → Linked devices → scan
hermes-signal allow +1<you>[,+1<others>]
hermes-signal doctor                   # everything ok
```
Send the bot a message: use *Note to Self* if you linked your own account. You should get a reply. If not, check `hermes-signal logs gateway` and `hermes-signal logs signal`.

## 5. Survivability tests
| Test | How | Expect |
|---|---|---|
| Gateway self-restart | `hermes gateway restart` | new PID in `hermes-signal status`; Signal still answers |
| Container isolation | create with `--kit-arg hermes-signal.isolation=containers`; first `hermes` waits for the image pull; then `hermes-signal doctor` | every line of the "Containers" block `ok`; `hermes-containers check` exits 0 |
| Daily auto-update | `hermes-signal doctor` shows "auto-update (12 h): on, next attempt …"; to force it, `echo 0 > ~/.hermes/.kit-autoupdate-next && hermes-signal restart autoupdate`, then `hermes-signal logs autoupdate` | `hermes update --yes` runs after the 5-minute settle; gateway respawns if the code moved |
| Update path | `hermes update` (or `hermes update --set-channel main` to force a change) | gateway log shows exit 75 → respawn on new version; `hermes --version` changed |
| Container restart | `sbx stop hs-local && sbx run hs-local` | supervisord back, signal-cli RUNNING, still linked |
| Re-create keeps state (local) | `sbx rm hs-local`, re-run with the **same `--name`** | volume reattached: bootstrap says "already installed", still linked |
| Detach (local) | close the terminal | sandbox keeps running (long-running@1); bot still answers |
| Crash recovery | `pkill -f 'signal-cli.*daemon'` | supervisord restarts it within seconds |

## 6. Cloud (amd64, real)
```bash
sbx --cloud secret set anthropic
sbx --cloud run --name hs-cloud docker.io/$NS/hermes-signal:1.0.0 \
  --kit-arg hermes-signal.skillsRepo=https://github.com/mcavage/skills
```
Repeat sections 3–5 (skip the "Detach" test; cloud keeps running anyway). **Pick Small or larger.** The cloud network policy is enforced, so `doctor`'s "reach chat.signal.org" and TLS-to-GitHub rows are the real test of the allowlist.

The web console works too: New → add a public kit → `$NS/hermes-signal:1.0.0`.

## If something fails
- Find the step in `README.md` → "Why it's built this way". Each mechanism is explained there along with the reason for it.
- Logs:
  - `~/.hermes/logs/kit-bootstrap.log`
  - `~/.hermes/logs/supervisor/{supervisord,gateway,signal-cli}.log`
  - `/var/log/sbx-kit-startup.log`
  - `/var/log/sbx-kits/hermes-signal/install-*.log`
- After editing the descriptor, rebuild the kit and create a **new** sandbox. Restarting doesn't re-read the kit.
