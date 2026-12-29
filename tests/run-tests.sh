#!/usr/bin/env bash
# ==============================================================================
# _devtools2-setup 시험 — sudo·Bitwarden 계정 없이 돌립니다.
#   bash tests/run-tests.sh                  기본 시험
#   DT2_TEST_NETWORK=1 bash tests/run-tests.sh   + Bitwarden CLI 실제 다운로드·SHA-256 확인
# ==============================================================================
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
T="$(mktemp -d)"
trap 'rm -rf -- "$T"' EXIT
PASS=0 FAIL=0
ok() { PASS=$((PASS + 1)); printf '  PASS  %s\n' "$1"; }
no() { FAIL=$((FAIL + 1)); printf '  FAIL  %s\n' "$1"; [ -z "${2:-}" ] || printf '        %s\n' "${2//$'\n'/$'\n'        }"; }
check() { if eval "$2"; then ok "$1"; else no "$1" "${3:-}"; fi; }

echo "▶ 1. 문법"
for f in install.sh lib/ui-lib lib/bw-lib; do
    check "bash -n $f" "bash -n '$ROOT/$f'"
done
if command -v shellcheck >/dev/null 2>&1; then
    out=$(cd "$ROOT" && shellcheck -x -S warning install.sh lib/ui-lib 2>&1)
    check "shellcheck (install.sh·ui-lib)" '[ -z "$out" ]' "$out"
else
    echo "  SKIP  shellcheck 없음"
fi

# PowerShell 문법·정의 없는 함수 호출 검사 (pwsh 가 있을 때 — GitHub Actions ubuntu 에는 기본 포함, WSL 은 pwsh.exe)
PS_BIN="" PS_ROOT="$ROOT"
if command -v pwsh >/dev/null 2>&1; then
    PS_BIN=pwsh
elif command -v pwsh.exe >/dev/null 2>&1 && command -v wslpath >/dev/null 2>&1; then
    PS_BIN=pwsh.exe PS_ROOT="$(wslpath -w "$ROOT")"
fi
if [ -n "$PS_BIN" ]; then
    out=$(timeout 120 "$PS_BIN" -NoProfile -Command "
[Console]::OutputEncoding = [Text.UTF8Encoding]::new(\$false); \$root = '$PS_ROOT'; \$defs = @{}; \$bad = @()
foreach (\$f in 'install.ps1', 'lib/ui.ps1') {
    \$t = [IO.File]::ReadAllText((Join-Path \$root \$f), [Text.UTF8Encoding]::new(\$false)); \$e = \$null
    \$a = [System.Management.Automation.Language.Parser]::ParseInput(\$t, [ref]\$null, [ref]\$e)
    if (\$e) { \$bad += \$e | ForEach-Object { \"\$f L\$(\$_.Extent.StartLineNumber): \$(\$_.Message)\" } }
    \$a.FindAll({ \$args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, \$true) | ForEach-Object { \$defs[\$_.Name] = 1 }
}
\$t = [IO.File]::ReadAllText((Join-Path \$root 'install.ps1'), [Text.UTF8Encoding]::new(\$false))
\$a = [System.Management.Automation.Language.Parser]::ParseInput(\$t, [ref]\$null, [ref]\$null)
# Windows 에만 있는 명령은 리눅스 pwsh(GitHub Actions ubuntu)에서 Get-Command 로 못 찾으므로 정의된 것으로 봄 (PS 5.1 은 \$IsWindows 가 없음 → Windows)
if (\$IsWindows -eq \$false) { 'Get-CimInstance', 'Get-WindowsOptionalFeature', 'Enable-WindowsOptionalFeature', 'wsl', 'wsl.exe', 'Get-Acl', 'icacls.exe' | ForEach-Object { \$defs[\$_] = 1 } }
\$a.FindAll({ \$args[0] -is [System.Management.Automation.Language.CommandAst] }, \$true) | ForEach-Object { \$_.GetCommandName() } |
    Where-Object { \$_ -and -not \$defs[\$_] -and -not (Get-Command \$_ -ErrorAction SilentlyContinue) } | Sort-Object -Unique |
    ForEach-Object { \$bad += \"정의 없는 함수: \$_\" }
\$bad" 2>&1 | tr -d '\r')
    check "install.ps1·ui.ps1 문법과 함수 정의 ($PS_BIN)" '[ -z "$out" ]' "$out"
    # 입력값 정리(ConvertTo-Dt2CleanInput)가 bash 의 dt2_clean_input 과 같은 결과를 내는지
    out=$(timeout 60 "$PS_BIN" -NoProfile -Command "
[Console]::OutputEncoding = [Text.UTF8Encoding]::new(\$false)
. ([scriptblock]::Create([IO.File]::ReadAllText((Join-Path '$PS_ROOT' 'lib/ui.ps1'), [Text.UTF8Encoding]::new(\$false))))
@(([string][char]0x3000 + ' a b  '), ([string][char]27 + '[23;8~abc'), ([string][char]0x200B + 'x' + [string][char]0xFEFF + 'y')) | ForEach-Object { '[' + (ConvertTo-Dt2CleanInput \$_) + ']' }
" 2>&1 | tr -d '\r' | tr '\n' ' ')
    check "Windows 입력값 정리: 앞뒤·전각 공백, Esc 신호, 폭 없는 공백·BOM ($PS_BIN)" '[ "$out" = "[a b] [abc] [xy] " ]' "$out"
    # 공용 함수를 가짜 wsl.exe 로 실행: 배포판 이름 목록(UTF-16 의 NUL·하나뿐일 때 첫 글자만 나오던 것), 승격 창에 넘길 값, 내려받기 실패 이유
    out=$(timeout 60 "$PS_BIN" -NoProfile -Command "
[Console]::OutputEncoding = [Text.UTF8Encoding]::new(\$false)
. ([scriptblock]::Create([IO.File]::ReadAllText((Join-Path '$PS_ROOT' 'lib/ui.ps1'), [Text.UTF8Encoding]::new(\$false))))
\$nul = [string][char]0; \$script:rc = 0; \$script:lines = @()
function wsl.exe { \$global:LASTEXITCODE = \$script:rc; \$script:lines }
\$script:lines = @(('d' + \$nul + 'e' + \$nul + 'v'), \$nul, ''); \$n = @(Get-Dt2WslDistroNames); 'A=' + \$n.Count + '/' + \$n[0]
\$script:lines = @('devtools2-old', 'x y'); 'B=' + (Test-WslDistroRunning 'devtools2') + '/' + (Test-WslDistroRunning 'x y')
\$script:rc = 1; \$script:lines = @('There are no running distributions.'); 'C=' + @(Get-Dt2WslDistroNames -Running).Count
\$env:DT2_KEEP_ACCOUNT = 'No'; \$env:BW_DEFAULT_PAT_ITEM = 'a''b c'; 'D=' + (Get-Dt2ElevationEnvPrefix)
\$env:DT2_KEEP_ACCOUNT = ''; \$env:BW_DEFAULT_PAT_ITEM = 'a' + [char]34; 'E=[' + (Get-Dt2ElevationEnvPrefix) + ']'
\$t = Join-Path ([IO.Path]::GetTempPath()) ('dt2dl' + \$PID); \$log = @(Download-WithProgress -Url 'http://127.0.0.1:9/f' -DestinationPath \$t -Description 'F' 6>&1 | ForEach-Object { [string]\$_ })
'F=' + [bool](\$log -match 'F 다운로드 실패 \(127\.0\.0\.1\): \S') + '/' + \$log[-1] + '/' + (Test-Path \$t)
# 받던 중에 끊는 서버: 처음 두 번은 일부만 보내고 끊고 세 번째에 끝까지 보냄 → 다시 받아 성공해야 함
function Start-Sleep { }
\$l = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback, 0); \$l.Start(); \$srv = [powershell]::Create().AddScript({ param(\$l)
    foreach (\$size in 300000, 700000, 1000000) {
        \$c = \$l.AcceptTcpClient(); \$s = \$c.GetStream(); \$b = New-Object byte[] 4096; [void]\$s.Read(\$b, 0, 4096); \$nl = [string][char]13 + [char]10
        \$h = [Text.Encoding]::ASCII.GetBytes('HTTP/1.1 200 OK' + \$nl + 'Content-Length: 1000000' + \$nl + 'Connection: close' + \$nl + \$nl); \$s.Write(\$h, 0, \$h.Length)
        \$s.Write((New-Object byte[] \$size), 0, \$size); \$s.Flush(); \$c.Close()
    } }).AddArgument(\$l); \$null = \$srv.BeginInvoke()
\$log = @(Download-WithProgress -Url ('http://127.0.0.1:' + \$l.LocalEndpoint.Port + '/f') -DestinationPath \$t -Description 'G' 6>&1 | ForEach-Object { [string]\$_ }); \$l.Stop()
'G=' + \$log[-1] + '/' + @(\$log -match '다시 받습니다 \([23]/4\): \S').Count + '/' + (Get-Item \$t).Length; Remove-Item \$t
" 2>&1 | tr -d '\r')
    want="A=1/dev
B=False/True
C=0
D=\$env:DT2_KEEP_ACCOUNT='n'; \$env:BW_DEFAULT_PAT_ITEM='a''b c'; 
E=[]
F=True/False/False
G=True/2/1000000"
    check "Windows 공용 함수: 배포판 이름 목록·승격 창에 넘길 값·내려받기 실패 이유·끊기면 다시 받기 ($PS_BIN)" '[ "$out" = "$want" ]' "$out"
    # Microsoft 목록을 못 받았을 때 쓰는 Ubuntu 공식 배포 서버 목록(가짜 응답): LTS 만, 그 버전의 가장 새 이미지와 SHA256
    out=$(timeout 60 "$PS_BIN" -NoProfile -Command "
\$t = [IO.File]::ReadAllText((Join-Path '$PS_ROOT' 'install.ps1'), [Text.UTF8Encoding]::new(\$false))
\$a = [System.Management.Automation.Language.Parser]::ParseInput(\$t, [ref]\$null, [ref]\$null)
. ([scriptblock]::Create((\$a.Find({ \$args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] -and \$args[0].Name -eq 'Get-Dt2UbuntuReleaseImages' }, \$true)).Extent.Text))
\$script:list = \$true
function Invoke-RestMethod { param(\$Uri, \$TimeoutSec, \$ErrorAction)
    if (\$Uri -notlike '*/SHA256SUMS') { if (\$script:list) { return '<a href=\"24.04/\"><a href=\"25.04/\"><a href=\"26.04.1/\"><a href=\"26.04/\"><a href=\"26.10/\">' }; throw 'x' }
    if (\$Uri -notmatch '/(2[46]\.04)/') { throw 'x' }
    \$v = \$Matches[1]; \$r = if (\$Uri -like '*cdimage*') { 'arm64' } else { 'amd64' }
    (('a' * 64) + \" *ubuntu-\$v-wsl-\$r.wsl\"), (('B' * 64) + \" *ubuntu-\$v.10-wsl-\$r.wsl\"), (('c' * 64) + \" *ubuntu-\$v.9-wsl-\$r.wsl\"), (('d' * 64) + \" *ubuntu-\$v.11-desktop-\$r.iso\") -join [char]10 }
function Show(\$x) { (@(\$x) | ForEach-Object { \$_.Ver + '=' + (\$_.Url -replace '^https://', '') + '=' + \$_.Sha256.Substring(0, 2) }) -join ' ' }
Show (Get-Dt2UbuntuReleaseImages -Arm64 \$false -Keep 1); Show (Get-Dt2UbuntuReleaseImages -Arm64 \$true)
\$script:list = \$false; (@(Get-Dt2UbuntuReleaseImages -Arm64 \$false) | ForEach-Object { \$_.Ver }) -join ' '
" 2>&1 | tr -d '\r')
    want="26.04=releases.ubuntu.com/26.04/ubuntu-26.04.10-wsl-amd64.wsl=bb
26.04=cdimage.ubuntu.com/releases/26.04/release/ubuntu-26.04.10-wsl-arm64.wsl=bb 24.04=cdimage.ubuntu.com/releases/24.04/release/ubuntu-24.04.10-wsl-arm64.wsl=bb
26.04 24.04"
    check "Ubuntu 버전 목록(Microsoft 목록 실패 때): 26.04 포함 LTS 의 가장 새 이미지·SHA256 ($PS_BIN)" '[ "$out" = "$want" ]' "$out"
    # ARM64 Windows 판별: x64 로 흉내 내어 도는 PowerShell 에서도 PC 의 CPU 를 봐야 함(틀리면 x86-64 용 Ubuntu 를 받아 배포판이 켜지지 않음)
    out=$(timeout 60 "$PS_BIN" -NoProfile -Command "
. ([scriptblock]::Create([IO.File]::ReadAllText((Join-Path '$PS_ROOT' 'lib/ui.ps1'), [Text.UTF8Encoding]::new(\$false))))
function Get-CimInstance { if (\$script:cpu -lt 0) { throw 'x' }; [pscustomobject]@{ Architecture = [uint16]\$script:cpu } }
\$env:PROCESSOR_ARCHITEW6432 = \$null
(@(@('ARM64', 'ARMv8 (64-bit) Family 8', 12), @('AMD64', 'ARMv8 (64-bit) Family 8', -1), @('AMD64', 'Intel64 Family 6', 12), @('AMD64', 'Intel64 Family 6', 9), @('AMD64', 'Intel64 Family 6', -1)) | ForEach-Object {
    \$env:PROCESSOR_ARCHITECTURE = \$_[0]; \$env:PROCESSOR_IDENTIFIER = \$_[1]; \$script:cpu = \$_[2]; Test-Dt2Arm64Windows }) -join ' '
" 2>&1 | tr -d '\r')
    check "ARM64 Windows 판별: 흉내 내어 도는 PowerShell 에서도 PC 의 CPU 를 봄 ($PS_BIN)" '[ "$out" = "True True True False False" ]' "$out"
else
    echo "  SKIP  pwsh 없음 (PowerShell 검사)"
fi

# 함수만 불러오는 셸: HOME 을 임시 폴더로 바꿔 이 PC 의 설정을 건드리지 않음
run() {
    HOME="$T/home" XDG_CONFIG_HOME="$T/home/.config" GIT_CONFIG_NOSYSTEM=1 DT2_NONINTERACTIVE=1 bash -c "
set -uo pipefail
source '$ROOT/install.sh'
source '$ROOT/lib/ui-lib'
source '$ROOT/lib/bw-lib'
_sudo() { \"\$@\"; }; dt2_sudo_auth() { :; }
$1" 2>&1
}

echo "▶ 지원하는 CPU"
# 커널만 64비트인 32비트 배포판(uname 은 aarch64, dpkg 는 armhf)도 막아야 함 — 답하지 않는 dpkg(-)는 dpkg 가 없는 배포판
out=$(run 'uname() { echo "$U"; }; dpkg() { [ "$D" != - ] && echo "$D"; }
for c in "amd64 x86_64" "arm64 aarch64" "- x86_64" "- aarch64" "armhf aarch64" "i386 x86_64" "- riscv64"; do read -r D U <<<"$c"; (_check_cpu) >/dev/null 2>&1 && echo o || echo x; done' | paste -sd' ')
check "x86-64·ARM64 의 64비트 배포판만 받는가" '[ "$out" = "o o o o x x x" ]' "$out"

echo "▶ Bitwarden 세션 오류 안내 (가짜 bw)"
out=$(run '
bw() { echo "Vault is locked." >&2; return 1; }; _BW_SESSION_FILE=$(mktemp)
for c in "bw_get_folder_ids F" "bw_get_items_by_folder_ids id1" "_bw_search_raw N"; do
    echo k >"$_BW_SESSION_FILE"; BW_SESSION=k; $c && echo "성공으로 봄"; [ -e "$_BW_SESSION_FILE" ] && echo "세션 파일이 남음"
done
bw() { printf "(node:1) Warning: x\n\nnetwork error\n    at y\n" >&2; return 1; }; echo k >"$_BW_SESSION_FILE"; _bw_search_raw N || echo "그 밖 $(cat "$_BW_SESSION_FILE")"; rm -f "$_BW_SESSION_FILE"')
check "잠김·만료면 안내하고 저장된 세션을 지우며, 그 밖의 오류면 이유를 보여 주고 세션을 그대로 둠" '[ "$out" = "❌ Bitwarden 세션이 만료되었습니다.
❌ Bitwarden 세션이 만료되었습니다.
❌ Bitwarden 세션이 만료되었습니다. 다시 실행해주세요.
❌ Bitwarden 에서 읽지 못했습니다: network error
그 밖 k" ]' "$out"
mkdir -p "$T/home"

# 물려받은 BW_SESSION 과 저장된 세션이 다르면 유효한 쪽을 쓰고(비밀번호를 다시 묻지 않음), 같거나 하나뿐이면 bw status 를 더 부르지 않음
#   인수: <물려받은 세션> <저장된 세션> <bw 가 받아 주는 세션> — 출력: 결과 세션, 비밀번호를 물었는지(ASK), bw status 횟수
sess_pick() {
    run "_BW_SESSION_FILE=\$(mktemp); [ -z '$2' ] && rm -f \"\$_BW_SESSION_FILE\" || echo '$2' >\"\$_BW_SESSION_FILE\"
[ -z '$1' ] && unset BW_SESSION || export BW_SESSION='$1'; n=\$(mktemp)
bw() { [ \"\$1\" = status ] || return 0; echo x >>\"\$n\"; [ \"\${BW_SESSION:-}\" = '$3' ] && echo '{\"status\":\"unlocked\"}' || echo '{\"status\":\"locked\"}'; }
bw_sync_if_stale() { :; }; _bw_do_unlock() { BW_SESSION=ASK; }
bw_ensure_session; echo \"\$BW_SESSION \$(grep -c x \"\$n\")\"; rm -f \"\$_BW_SESSION_FILE\"* \"\$n\"" | tail -n 1
}
out="$(sess_pick old new new) / $(sess_pick new old new) / $(sess_pick "" new new) / $(sess_pick new new new) / $(sess_pick old old2 new) / $(sess_pick old "" new) / $(sess_pick new "" new)"
check "세션 고르기: 물려받은 값이 옛것이면 저장된 세션, 저장된 값이 옛것이면 물려받은 세션, 둘 다 옛것일 때만 비밀번호" \
    '[ "$out" = "new 2 / new 2 / new 1 / new 1 / ASK 2 / ASK 1 / new 1" ]' "$out"

echo "▶ 경로 입력 (prompt_path — 맨 앞의 ~ 만 홈으로)"
out=$(run 'for p in "~/a b" "~" "~other/x" "./~/x" "/abs" ""; do prompt_path v 경로 "$p" >/dev/null; printf "[%s]" "$v"; done')
check "~ 와 ~/ 만 홈으로 바꾸고 나머지는 그대로" '[ "$(tail -n 1 <<<"$out")" = "[$T/home/a b][$T/home][~other/x][./~/x][/abs][]" ]' "$out"

echo "▶ 2. 계정 사용 질문"
check "DT2_KEEP_ACCOUNT=y → y" '[ "$(run "DT2_KEEP_ACCOUNT=y; _ask_keep_account; echo \$KEEP")" = y ]'
check "DT2_KEEP_ACCOUNT=N → n" '[ "$(run "DT2_KEEP_ACCOUNT=N; _ask_keep_account; echo \$KEEP")" = n ]'
out=$(run "DT2_KEEP_ACCOUNT=x; _ask_keep_account; echo KEEP=\$KEEP")
check "잘못된 값 → 거부" 'grep -q "y 또는 n" <<<"$out" && ! grep -q "KEEP=" <<<"$out"' "$out"
out=$(run "unset DT2_KEEP_ACCOUNT; _ask_keep_account; echo KEEP=\$KEEP")
check "터미널 없음·값 없음 → 거부 (기본값 없음)" 'grep -q "DT2_KEEP_ACCOUNT=y 또는 n" <<<"$out" && ! grep -q "KEEP=" <<<"$out"' "$out"

echo "▶ 2-0. 저장된 계정 확인 (_detect_account — 접근되면 묻지 않음, 남의 계정·PAT 만료·네트워크 구분)"
git config --file "$T/home/.gitconfig" credential.helper store
printf 'https://tester:fake-pat-000@github.com\n' >"$T/home/.git-credentials"
cred_md5=$(md5sum <"$T/home/.git-credentials")
NOACC='_check_repo_access() { ACC_GIT_ERR="remote: Repository not found."; return 1; }'
OTHER="$NOACC; bw_github_token_check() { echo someone; return 0; }"
EXPIRED="$NOACC; bw_github_token_check() { return 1; }"
OFFLINE="$NOACC; bw_github_token_check() { return 2; }"
out=$(run "_check_repo_access() { return 0; }; unset DT2_KEEP_ACCOUNT; _ask_keep_account; echo KEEP=\$KEEP STATE=\$ACC_STATE")
check "접근되는 계정 → 묻지 않고 그대로(y), 계정 이름과 진행 안내 표시" 'grep -q "KEEP=y STATE=ok" <<<"$out" && grep -q "(tester)" <<<"$out" && grep -q "그대로 진행" <<<"$out" && ! grep -q "선택" <<<"$out"' "$out"
out=$(run "$OTHER; _detect_account; echo STATE=\$ACC_STATE LOGIN=\$ACC_LOGIN")
check "PAT 유효·권한 없음 → other(다른 사람의 계정)" 'grep -q "STATE=other LOGIN=someone" <<<"$out"' "$out"
out=$(run "$EXPIRED; _detect_account; echo STATE=\$ACC_STATE")
check "401 → expired(PAT 만료·폐기)" 'grep -q "STATE=expired" <<<"$out"' "$out"
# ls-remote 가 GitHub 의 답 없이(네트워크) 실패하고 API 는 200 — 다른 사람의 계정으로 판정하지 않음
NETFAIL="bw_github_token_check() { echo tester; return 0; }"
out=$(run "_check_repo_access() { ACC_GIT_ERR=\"fatal: Could not resolve host: github.com\"; return 128; }; $NETFAIL; _detect_account; echo STATE=\$ACC_STATE")
check "PAT 유효·저장소 확인이 네트워크로 실패 → offline(남의 계정 아님)" 'grep -q "STATE=offline" <<<"$out"' "$out"
out=$(run "n=0; _check_repo_access() { n=\$((n+1)); [ \$n -ge 2 ] && return 0; ACC_GIT_ERR=\"timeout\"; return 124; }; $NETFAIL; _detect_account; echo STATE=\$ACC_STATE")
check "PAT 유효·저장소 확인이 한 번 일시 실패 → 다시 해 보고 ok" 'grep -q "STATE=ok" <<<"$out"' "$out"
out=$(run "$OFFLINE; unset DT2_KEEP_ACCOUNT; _ask_keep_account; echo KEEP=\$KEEP")
check "확인 불가(네트워크) → 진행하지 않고 네트워크 안내" 'grep -q "네트워크" <<<"$out" && ! grep -q "KEEP=" <<<"$out"' "$out"
out=$(run "$OTHER; unset DT2_KEEP_ACCOUNT; _ask_keep_account; echo KEEP=\$KEEP")
check "다른 사람의 계정·터미널 없음 → 진행하지 않음" '! grep -q "KEEP=" <<<"$out"' "$out"
out=$(run "$OTHER; DT2_KEEP_ACCOUNT=y; _ask_keep_account; echo KEEP=\$KEEP")
check "다른 사람의 계정 + DT2_KEEP_ACCOUNT=y → 거부하고 일회성 안내" 'grep -q "DT2_KEEP_ACCOUNT=n" <<<"$out" && ! grep -q "KEEP=" <<<"$out"' "$out"
out=$(run "$EXPIRED; DT2_KEEP_ACCOUNT=y; _ask_keep_account; echo KEEP=\$KEEP RENEW=\$RENEW")
check "PAT 만료 + DT2_KEEP_ACCOUNT=y → 갱신(RENEW=1)" 'grep -q "KEEP=y RENEW=1" <<<"$out"' "$out"
out=$(run "$EXPIRED; DT2_KEEP_ACCOUNT=n; _ask_keep_account; echo KEEP=\$KEEP RENEW=\$RENEW")
check "PAT 만료 + DT2_KEEP_ACCOUNT=n → 일회성" 'grep -q "KEEP=n RENEW=0" <<<"$out"' "$out"
if command -v script >/dev/null 2>&1; then
    # 실제 터미널에서 질문 답하기 (script 가 가상 터미널을 만듦)
    ask_tty() {
        printf '%s' "$2" | HOME="$T/home" GIT_CONFIG_NOSYSTEM=1 timeout 20 script -qec "bash -c 'source \"$ROOT/install.sh\"; source \"$ROOT/lib/ui-lib\"; source \"$ROOT/lib/bw-lib\"; $1; unset DT2_KEEP_ACCOUNT; _ask_keep_account; echo KEEP=\$KEEP RENEW=\$RENEW'; echo rc=\$?" /dev/null 2>&1 | tr -d '\r'
    }
    out=$(ask_tty "$EXPIRED" $'1\n')
    check "PAT 만료 질문: 1 → 갱신" 'grep -q "만료되었거나 폐기" <<<"$out" && grep -q "KEEP=y RENEW=1" <<<"$out"' "$out"
    out=$(ask_tty "$EXPIRED" $'9\n2\n')
    check "PAT 만료 질문: 잘못된 값은 다시 묻고 2 → 일회성" 'grep -q "1 2 3 중 하나를" <<<"$out" && grep -q "KEEP=n RENEW=0" <<<"$out"' "$out"
    out=$(ask_tty "$EXPIRED" $'3\n')
    check "PAT 만료 질문: 3 → 중단(130)" 'grep -q "rc=130" <<<"$out"' "$out"
    out=$(ask_tty "$OTHER" $'1\n')
    check "다른 사람의 계정 질문: 1 → 일회성 (갱신 선택지 없음)" 'grep -q "권한이 없습니다" <<<"$out" && ! grep -q "PAT 갱신" <<<"$out" && grep -q "KEEP=n" <<<"$out"' "$out"
else
    echo "  SKIP  터미널 질문 시험 (script 없음)"
fi
echo "▶ 5b. 쓰지 않으면 자동 잠금"
mkdir -p "$T/rt" && chmod 700 "$T/rt"
# 가짜 bw: 부른 명령을 기록만 함. 세션 파일은 임시 XDG_RUNTIME_DIR 에
idle() { XDG_RUNTIME_DIR="$T/rt" run "bw() { echo \"BW \$*\" >>'$T/bwlog'; }; $1"; }
rm -f "$T/bwlog"
out=$(idle '_bw_write_session_file key1; _bw_read_session_file; cat "$(_bw_used_stamp)"')
check "세션을 쓰면 마지막 사용 기록(내용 = 잠글 분)" '[ "$(printf "key1\n30")" = "$out" ]' "$out"
touch -d "-29 min" "$T/rt/bw_session.used"
out=$(idle '_bw_read_session_file && echo OK')
check "29분 지남 → 그대로 읽고 마지막 사용 갱신" 'grep -q "^OK" <<<"$out" && [ $(( $(date +%s) - $(stat -c %Y "$T/rt/bw_session.used") )) -lt 5 ] && [ ! -f "$T/bwlog" ]' "$out"
touch -d "-31 min" "$T/rt/bw_session.used"; : >"$T/rt/bw_session.synced"
out=$(idle '_bw_read_session_file && echo OK')
check "31분 지남 → bw lock, 세션·표시 파일 삭제, 안내" '! grep -q "^OK" <<<"$out" && grep -q "30분 동안 쓰지 않아" <<<"$out" && grep -qx "BW lock" "$T/bwlog" && [ ! -e "$T/rt/bw_session" ] && [ ! -e "$T/rt/bw_session.used" ] && [ ! -e "$T/rt/bw_session.synced" ]' "$out"
rm -f "$T/bwlog"
out=$(idle 'BW_IDLE_LOCK_MIN=0; _bw_write_session_file key2' ; touch -d "-300 min" "$T/rt/bw_session.used"; idle '_bw_read_session_file')
check "BW_IDLE_LOCK_MIN=0 → 잠그지 않음(기록된 값을 따름)" '[ "$out" = key2 ] && [ ! -f "$T/bwlog" ]' "$out"
out=$(idle 'BW_IDLE_LOCK_MIN=5; _bw_write_session_file key3' ; touch -d "-6 min" "$T/rt/bw_session.used"; idle 'bw_idle_lock_if_stale quiet && echo LOCKED')
check "주기 검사(quiet): 셸 환경 변수 없이 기록된 5분으로 잠그고 안내 없음" '[ "$out" = LOCKED ] && [ ! -e "$T/rt/bw_session" ]' "$out"
idle '_bw_write_session_file key4' >/dev/null; rm -f "$T/rt/bw_session.used"; touch -d "-40 min" "$T/rt/bw_session"
out=$(idle 'bw_idle_lock_if_stale quiet && echo LOCKED')
check "표시 파일 없는 예전 세션 → 세션 파일 시각으로 판단" '[ "$out" = LOCKED ]' "$out"
rm -f "$T/bwlog"
idle '_bw_write_session_file key5' >/dev/null; touch -d "-31 min" "$T/rt/bw_session.used"
out=$(idle 'export BW_SESSION=key5; _bw_do_unlock() { echo "UNLOCK sess=[${BW_SESSION:-}]"; return 1; }; bw() { echo "BW $*" >>"$XDG_RUNTIME_DIR/../bwlog"; [ "$1" = status ] && echo "{\"status\":\"locked\"}"; :; }; bw_ensure_session')
check "환경 변수로 물려받은 세션도 오래됐으면 잠그고 다시 잠금 해제" 'grep -q "UNLOCK sess=\[\]" <<<"$out" && grep -qx "BW lock" "$T/bwlog"' "$out"
ln -s "$T/elsewhere" "$T/rt/bw_session.used" 2>/dev/null; idle '_bw_write_session_file key6' >/dev/null
check "표시 파일이 링크면 따라 쓰지 않음" '[ ! -e "$T/elsewhere" ] && [ ! -L "$T/rt/bw_session.used" ]'

if [ "${DT2_TEST_NETWORK:-0}" = 1 ]; then
    # 실제 GitHub: 가짜 PAT 는 401 → 저장된 도우미를 썼다면 git 이 reject 로 이 줄을 지웠을 것
    out=$(run "_detect_account; echo STATE=\$ACC_STATE USER=\$ACC_USER")
    check "실제 GitHub: 가짜 PAT → expired, ~/.git-credentials 그대로 (네트워크)" 'grep -q "STATE=expired USER=tester" <<<"$out" && [ "$(md5sum <"$T/home/.git-credentials")" = "$cred_md5" ]' "$out"
else
    echo "  SKIP  실제 GitHub 401 판정·자격 증명 보존 (DT2_TEST_NETWORK=1)"
fi
check "확인 중 ~/.git-credentials 를 바꾸지 않음" '[ "$(md5sum <"$T/home/.git-credentials")" = "$cred_md5" ]'

echo "▶ 2-0-1. 만료된 PAT 갱신 (bw_setup_github_auth — 백업 후 교체, 남의 계정일 수 있으면 확인)"
FAKE_BW='bw_get_github_account() { BW_GH_USER=tester BW_GH_EMAIL=t@t BW_GH_PAT=new-pat-111; }; bw_setup_git_config() { :; }; bw_setup_gh_auth() { :; }'
out=$(run "$FAKE_BW; bw_github_token_check() { [ \"\$1\" = new-pat-111 ] && { echo tester; return 0; }; return 1; }; bw_setup_github_auth; echo rc=\$?")
check "만료 → Bitwarden 새 PAT 로 교체, 기존 파일 백업" 'grep -q "rc=0" <<<"$out" && grep -q "new-pat-111@github.com" "$T/home/.git-credentials" && ! grep -q fake-pat-000 "$T/home/.git-credentials" && grep -qs fake-pat-000 "$T"/home/.git-credentials.bak.*' "$out"
rm -f "$T"/home/.git-credentials.bak.*
printf 'https://tester:still-good@github.com\n' >"$T/home/.git-credentials"
FAKE_BW2='bw_get_github_account() { echo BW-OPENED; BW_GH_USER=tester BW_GH_EMAIL=t@t BW_GH_PAT=new-pat-111; }; bw_setup_git_config() { :; }; bw_setup_gh_auth() { echo "GH-LOGIN:$1:${3:-}"; }'
out=$(run "$FAKE_BW2; bw_github_token_check() { echo tester; return 0; }; bw_setup_github_auth; echo rc=\$?")
check "PAT 있음(유효) → 계정 표시, 변경 기본 N → Bitwarden 없이 저장된 PAT 로 gh 만 로그인" 'grep -q "계정 tester 의 유효한 GitHub PAT" <<<"$out" && grep -q "다른 계정 PAT 로 바꾸시겠습니까?" <<<"$out" && ! grep -q BW-OPENED <<<"$out" && grep -q "GH-LOGIN:still-good:$" <<<"$out" && grep -q still-good "$T/home/.git-credentials"' "$out"
out=$(run "$FAKE_BW2; bw_github_token_check() { return 2; }; bw_setup_github_auth; echo rc=\$?")
check "PAT 있음(네트워크로 확인 불가) → 확인 못 했다고 표시, 기본 N 이면 그대로" 'grep -q "확인하지 못함" <<<"$out" && ! grep -q BW-OPENED <<<"$out" && grep -q still-good "$T/home/.git-credentials"' "$out"
if command -v script >/dev/null 2>&1; then
    out=$(printf 'y\n' | HOME="$T/home" GIT_CONFIG_NOSYSTEM=1 timeout 20 script -qec "bash -c 'source \"$ROOT/lib/ui-lib\"; source \"$ROOT/lib/bw-lib\"; $FAKE_BW2; bw_github_token_check() { echo tester; return 0; }; bw_setup_github_auth; echo rc=\$?'" /dev/null 2>&1 | tr -d '\r')
    check "PAT 있음(유효) + 변경 y → Bitwarden 의 PAT 로 교체(백업), gh 도 다시 로그인" 'grep -q BW-OPENED <<<"$out" && grep -q "new-pat-111@github.com" "$T/home/.git-credentials" && grep -q "GH-LOGIN:new-pat-111:replace" <<<"$out" && grep -qs still-good "$T"/home/.git-credentials.bak.*' "$out"
    rm -f "$T"/home/.git-credentials.bak.*
fi
printf 'https://otherperson:old-pat@github.com\n' >"$T/home/.git-credentials"
out=$(run "$FAKE_BW; bw_github_token_check() { [ \"\$1\" = new-pat-111 ] && { echo tester; return 0; }; return 1; }; bw_setup_github_auth; echo rc=\$?")
check "저장된 이름이 Bitwarden·GitHub 계정과 모두 다르면 묻고, 기본(N)이면 바꾸지 않음" 'grep -q "계정(otherperson)과" <<<"$out" && grep -q "rc=1" <<<"$out" && grep -q old-pat "$T/home/.git-credentials"' "$out"
out=$(run "$FAKE_BW; bw_github_token_check() { return 1; }; bw_setup_github_auth; echo rc=\$?")
check "Bitwarden 의 PAT 도 만료면 바꾸지 않고 안내" 'grep -q "Bitwarden 의 PAT 도 만료" <<<"$out" && grep -q old-pat "$T/home/.git-credentials"' "$out"
if [ "${DT2_TEST_NETWORK:-0}" = 1 ]; then
    out=$(run "bw_github_token_check fake-pat-000; echo rc=\$?")
    check "실제 GitHub API: 가짜 PAT → 401(rc=1) (네트워크)" 'grep -q "rc=1" <<<"$out"' "$out"
fi
echo "▶ 2-0-2. 입력한 Bitwarden 항목 이름을 이어지는 설치 단계로 넘김 (BW_GH_ITEM → BW_DEFAULT_PAT_ITEM)"
FAKE_FIND='bw() { echo "{\"status\": \"unlocked\"}"; }; bw_ensure_session() { :; }; bw_find_item_live() { [ "$1" = my-item ] || [ "$1" = github.com-main ] || return 1; printf "tester\tt@t\tx\tpat-x\n"; }'
out=$(run "$FAKE_FIND; bw_get_github_account my-item; echo ITEM=\$BW_GH_ITEM")
check "항목 이름을 받아 찾으면 BW_GH_ITEM 에 기록" 'grep -q "ITEM=my-item" <<<"$out"' "$out"
out=$(run "$FAKE_FIND; bw_get_github_account; echo ITEM=\$BW_GH_ITEM")
check "엔터(기본값)로 찾으면 기본 항목 이름 기록" 'grep -q "ITEM=github.com-main" <<<"$out"' "$out"
out=$(run "KEEP=y; BW_GH_ITEM=my-item; DT2_KEEP_ACCOUNT_OUT='$T/keep.out'; _hand_off_account; echo DEF=\$BW_DEFAULT_PAT_ITEM; bash -c 'echo CHILD=\$BW_DEFAULT_PAT_ITEM'")
check "리눅스: 이어지는 설치 단계(자식 프로세스)의 기본 항목이 입력한 이름" 'grep -q "CHILD=my-item" <<<"$out"' "$out"
check "Windows: 결과 파일 keep=y/n, item=항목 이름(머리말로 읽음)" '[ "$(cat "$T/keep.out")" = "$(printf "keep=y\nitem=my-item")" ]' "$(cat "$T/keep.out" 2>&1)"
out=$(run "KEEP=n; unset BW_GH_ITEM; DT2_KEEP_ACCOUNT_OUT='$T/keep.out'; _hand_off_account; echo DEF=\$BW_DEFAULT_PAT_ITEM")
check "Bitwarden 을 열지 않았으면 기본값 그대로, 파일의 item= 은 빈 값" 'grep -q "DEF=github.com-main" <<<"$out" && [ "$(cat "$T/keep.out")" = "$(printf "keep=n\nitem=")" ]' "$out"
rm -f "$T/keep.out"

rm -f "$T/home/.git-credentials" "$T/home/.gitconfig" "$T"/home/.git-credentials.bak.*
out=$(run "unset DT2_KEEP_ACCOUNT; _detect_account; echo STATE=\$ACC_STATE")
check "저장된 계정 없음 → none (기존 y/n 질문으로)" 'grep -q "STATE=none" <<<"$out"' "$out"

echo "▶ 2-0-3. --ai (AI 로 고치기 위한 최소 준비 — 내 계정일 때만)"
NOACC='_check_repo_access() { ACC_GIT_ERR="remote: Repository not found."; return 1; }'
out=$(run "AI_ONLY=1; DT2_KEEP_ACCOUNT=n; _ask_keep_account; echo KEEP=\$KEEP")
check "--ai + 일회성(n) → 진행하지 않음" 'grep -q "내 계정으로만" <<<"$out" && ! grep -q "KEEP=" <<<"$out"' "$out"
printf 'https://tester:fake-pat-000@github.com\n' >"$T/home/.git-credentials"; git config --file "$T/home/.gitconfig" credential.helper store
out=$(run "$NOACC; bw_github_token_check() { echo someone; return 0; }; AI_ONLY=1; unset DT2_KEEP_ACCOUNT; _ask_keep_account; echo KEEP=\$KEEP")
check "--ai + 다른 사람의 계정 → 진행하지 않음" 'grep -q "다른 사람의 계정" <<<"$out" && ! grep -q "KEEP=" <<<"$out"' "$out"
out=$(run "$NOACC; bw_github_token_check() { return 1; }; AI_ONLY=1; unset DT2_KEEP_ACCOUNT; _ask_keep_account; echo KEEP=\$KEEP RENEW=\$RENEW")
check "--ai + PAT 만료 → 묻지 않고 갱신(RENEW=1)" 'grep -q "KEEP=y RENEW=1" <<<"$out" && ! grep -q "선택" <<<"$out"' "$out"
rm -f "$T/home/.git-credentials" "$T/home/.gitconfig"
out=$(run "AI_ONLY=1; unset DT2_KEEP_ACCOUNT; _ask_keep_account; echo KEEP=\$KEEP")
check "--ai + 저장된 계정 없음 → 묻지 않고 내 계정(y)으로 Bitwarden 에서 읽기" 'grep -q "KEEP=y" <<<"$out" && ! grep -q "선택" <<<"$out"' "$out"
mkdir -p "$T/aidt2/scripts/linux/dev-env"
for f in tool.setup-agents.sh tool.setup-agent-notes.sh; do printf 'echo "RAN %s $*" >>"%s"\n' "$f" "$T/ai.log" >"$T/aidt2/scripts/linux/dev-env/$f"; done
out=$(run "DT2_DIR='$T/aidt2'; _run_ai_setup")
check "--ai 실행: 에이전트 CLI → AI 공통 설정(--now) 순서로만 실행" '[ "$(cat "$T/ai.log" 2>/dev/null)" = "$(printf "RAN tool.setup-agents.sh \nRAN tool.setup-agent-notes.sh --now")" ] && grep -q "준비를 마쳤습니다" <<<"$out"' "$out $(cat "$T/ai.log" 2>&1)"
grep -q 'if \[ "${1:-}" = "--ai" \]; then' "$ROOT/install.sh"
check "main 이 --ai 인수를 받음" '[ $? -eq 0 ]'
rm -rf "$T/aidt2" "$T/ai.log"

echo "▶ 2-1. 입력값 정리 (dt2_clean_input — prompt_read 가 모든 입력에 적용)"
clean() { LANG=C.UTF-8 LC_ALL=C.UTF-8 bash -c 'source "$1"; v="$2"; dt2_clean_input v; printf "%s" "$v"' _ "$ROOT/lib/ui-lib" "$1"; }
check "앞뒤 공백·전각 공백 자름, 가운데 공백은 유지" '[ "$(clean $'"'"'\xe3\x80\x80 a b  '"'"')" = "a b" ]'
check "Esc 키 신호 제거" '[ "$(clean $'"'"'\e[23;8~abc'"'"')" = "abc" ]'
check "깨진 한글 조합 바이트 제거, 정상 한글은 유지" '[ "$(clean $'"'"'\xe3\x84한글'"'"')" = "한글" ]'
check "폭 없는 공백·BOM 제거" '[ "$(clean $'"'"'\xe2\x80\x8bx\xef\xbb\xbfy'"'"')" = "xy" ]'

# 설치 단계 스크립트는 set -euo pipefail 이라 정리 함수 안의 명령 하나만 실패해도 입력 직후 스크립트가 끝납니다
# (예전: shopt -p extglob 이 종료 코드 1 → npm 설치 방식 질문 직후 "핵심 도구 설치 실패").
strict_clean() { bash -c 'set -euo pipefail; source "$1"; v="$2"; dt2_clean_input v; printf "[%s]" "$v"' _ "$ROOT/lib/ui-lib" "$1" 2>&1; }
check "set -euo pipefail 에서도 끝나지 않음 (빈 입력)" '[ "$(strict_clean "")" = "[]" ]' "$(strict_clean "")"
check "set -euo pipefail 에서도 끝나지 않음 (보통 입력)" '[ "$(strict_clean " 1 ")" = "[1]" ]' "$(strict_clean " 1 ")"

echo "▶ 3. 일회성 git 자격 증명 (PAT 를 파일에 남기지 않음)"
git config --file "$T/home/.gitconfig" credential.helper store
out=$(run "KEEP=n; BW_GH_USER=tester; BW_GH_PAT=pat-secret-123
printf 'protocol=https\nhost=github.com\n\n' | _git credential fill")
check "도우미가 메모리의 계정을 돌려줌" 'grep -qx "username=tester" <<<"$out" && grep -qx "password=pat-secret-123" <<<"$out"' "$out"
run "KEEP=n; BW_GH_USER=tester; BW_GH_PAT=pat-secret-123
printf 'protocol=https\nhost=github.com\nusername=tester\npassword=pat-secret-123\n\n' | _git credential approve" >/dev/null
check "기존 store 도우미를 꺼서 ~/.git-credentials 에 저장 안 됨" '! grep -rqs "pat-secret-123" "$T/home"'
out=$(run "KEEP=y; printf 'protocol=https\nhost=github.com\nusername=me\npassword=kept\n\n' | _git credential approve; cat \"\$HOME/.git-credentials\"")
check "y 이면 이 PC 의 도우미를 그대로 씀 (대조)" 'grep -q "me:kept@github.com" <<<"$out"' "$out"
rm -f "$T/home/.git-credentials"

echo "▶ 3-1. 저장소 계정별 PAT (Bitwarden 필드 PAT_<계정> — 그 계정의 저장소에만, 나머지는 기본 PAT)"
# Bitwarden 항목: 기본 PAT + PAT_OrgX(대소문자 무관) + 규칙에 안 맞는 이름·공백 든 값(건너뜀), notes 는 여러 줄
cat >"$T/item.json" <<'JSON'
[{"name":"gh-item","login":{"username":"tester@example.com","password":"pw"},"notes":"줄1\n줄2",
  "fields":[{"name":"PAT","value":"ghp_default"},{"name":"PAT_OrgX","value":"github_pat_orgx"},
            {"name":"PAT_bad name","value":"x"},{"name":"PAT_spaced","value":"a b"},{"name":"user.name","value":"tester"}]}]
JSON
out=$(run "bw_find_item_by_name \"\$(cat '$T/item.json')\"\$'\n---ITEM_SPLIT---\n' gh-item | head -n 1 | cut -f4,5")
check "항목 파싱: 4칸 기본 PAT, 5칸 계정별 PAT(소문자, 규칙 밖 이름·공백 값 제외)" '[ "$out" = "$(printf "ghp_default\torgx=github_pat_orgx")" ]' "$out"
out=$(run 'for u in https://github.com/OrgX/r.git https://github.com/orgx https://github.com git@github.com:orgx/r.git; do printf "[%s]" "$(bw_repo_owner "$u")"; done')
check "주소에서 계정 이름(소문자)" '[ "$out" = "[orgx][orgx][][orgx]" ]' "$out"
out=$(run 'P="orgx=github_pat_orgx other=github_pat_other"; for u in https://github.com/OrgX/r.git https://github.com/orgxyz/r.git https://github.com/devershq/r.git; do printf "[%s]" "$(bw_pick_pat "$u" ghp_default "$P")"; done')
check "PAT 고르기: 그 계정만 전용 PAT, 이름 앞부분만 같은 계정·다른 계정은 기본 PAT" '[ "$out" = "[github_pat_orgx][ghp_default][ghp_default]" ]' "$out"
FAKE_FIND6='bw() { echo "{\"status\": \"unlocked\"}"; }; bw_ensure_session() { :; }; bw_find_item_live() { printf "tester\tt@t\tx\tghp_default\torgx=github_pat_orgx\tnote1\nnote2\n"; }'
out=$(run "$FAKE_FIND6; bw_get_github_account gh-item >/dev/null; echo \"USER=\$BW_GH_USER EMAIL=\$BW_GH_EMAIL PAT=\$BW_GH_PAT OWN=\$BW_GH_OWNER_PATS\"")
check "bw_get_github_account: 기본 PAT 와 계정별 PAT 를 따로 담고, notes 가 여러 줄이어도 이름·이메일·PAT 에 섞이지 않음" '[ "$out" = "USER=tester EMAIL=t@t PAT=ghp_default OWN=orgx=github_pat_orgx" ]' "$out"
out=$(run "KEEP=n; BW_GH_USER=tester; BW_GH_PAT=ghp_default; BW_GH_OWNER_PATS='devershq=github_pat_dt2'
printf 'url=%s\n\n' \"\$DT2_REPO_URL\" | _git credential fill | grep ^password=")
check "일회성 clone: DevTools2 저장소 계정의 PAT_<계정> 이 있으면 그것을 씀" '[ "$out" = "password=github_pat_dt2" ]' "$out"
# 저장: 기본 PAT 는 ~/.git-credentials, 계정별 PAT 는 전용 파일 + 주소별 도우미 — 실제 git 이 주소에 따라 고르는가
printf 'https://tester:ghp_default@github.com\n' >"$T/home/.git-credentials"
run "bw_save_owner_git_credentials 'orgx=github_pat_orgx' tester; bw_save_owner_git_credentials 'orgx=github_pat_orgx2' tester" >/dev/null
fill() { run "printf 'url=%s\n\n' '$1' | git credential fill 2>/dev/null | grep ^password="; }
check "git 이 orgx 저장소에는 전용 PAT 를 줌(다시 저장하면 새 값)" '[ "$(fill https://github.com/orgx/r.git)" = "password=github_pat_orgx2" ]' "$(fill https://github.com/orgx/r.git)"
check "다른 계정·이름 앞부분만 같은 계정에는 기본 PAT" '[ "$(fill https://github.com/orgxyz/r.git)" = "password=ghp_default" ] && [ "$(fill https://github.com/devershq/r.git)" = "password=ghp_default" ]'
out=$(git config --file "$T/home/.gitconfig" --get-all credential.https://github.com/orgx.helper | tr '\n' '|')
check "다시 실행해도 도우미 설정이 쌓이지 않음(빈 값 + store 두 줄)" '[ "$out" = "|store --file \"$T/home/.config/git/credentials-orgx\"|" ]' "$out"
check "전용 PAT 파일은 소유자 전용(600)" '[ "$(stat -c %a "$T/home/.config/git/credentials-orgx")" = 600 ]'
out=$(run "bw_read_stored_github_credential https://github.com/orgx/r.git && echo \"\$BW_STORED_GH_PAT\"; bw_read_stored_github_credential github.com && echo \"\$BW_STORED_GH_PAT\"")
check "저장된 계정 읽기: 저장소 주소면 그 계정의 PAT, 호스트면 기본 PAT" '[ "$out" = "$(printf "github_pat_orgx2\nghp_default")" ]' "$out"
git config --file "$T/home/.gitconfig" --unset-all credential.https://github.com/orgx.helper
rm -rf "$T/home/.git-credentials" "$T/home/.config/git" "$T/item.json"

echo "▶ 4. 저장소 준비 (_sync_repo, 로컬 저장소로)"
src="$T/src"
git init -q -b main "$src" && git -C "$src" -c user.name=t -c user.email=t@t commit -q --allow-empty -m one
out=$(run "KEEP=n; BW_GH_USER=u; BW_GH_PAT=p; DT2_DIR='$T/dt2'; DT2_REPO_URL='$src'; _sync_repo")
check "없으면 clone" '[ -d "$T/dt2/.git" ]' "$out"
git -C "$src" -c user.name=t -c user.email=t@t commit -q --allow-empty -m two
out=$(run "KEEP=n; BW_GH_USER=u; BW_GH_PAT=p; DT2_DIR='$T/dt2'; DT2_REPO_URL='$src'; _sync_repo")
check "있으면 최신으로 fast-forward" '[ "$(git -C "$T/dt2" log -1 --format=%s)" = two ]' "$out"
# 커밋하지 않은 수정: 원격 변경과 다른 파일이면 받고 수정은 남김, 같은 파일이면 git 이 막아 그대로(수정도 그대로)
echo x >"$T/dt2/local.txt" && git -C "$T/dt2" add local.txt
echo s >"$src/shared.txt" && git -C "$src" add shared.txt && git -C "$src" -c user.name=t -c user.email=t@t commit -q -m three
out=$(run "KEEP=n; BW_GH_USER=u; BW_GH_PAT=p; DT2_DIR='$T/dt2'; DT2_REPO_URL='$src'; _sync_repo")
check "고친 파일이 원격 변경과 겹치지 않으면 최신으로 맞추고 수정은 남김" '[ "$(git -C "$T/dt2" log -1 --format=%s)" = three ] && [ "$(cat "$T/dt2/local.txt")" = x ]' "$out"
echo mine >"$T/dt2/shared.txt"
echo theirs >"$src/shared.txt" && git -C "$src" -c user.name=t -c user.email=t@t commit -q -am three-b
out=$(run "KEEP=n; BW_GH_USER=u; BW_GH_PAT=p; DT2_DIR='$T/dt2'; DT2_REPO_URL='$src'; _sync_repo")
check "고친 파일이 원격 변경과 겹치면 맞추지 않고 수정도 그대로" '[ "$(git -C "$T/dt2" log -1 --format=%s)" = three ] && [ "$(cat "$T/dt2/shared.txt")" = mine ] && grep -q "같은 파일" <<<"$out"' "$out"
git -C "$T/dt2" reset -q --hard && git -C "$T/dt2" clean -qfd
sub="$T/sub"; git init -q -b main "$sub" && echo a >"$sub/a.sh" && git -C "$sub" add a.sh && git -C "$sub" -c user.name=t -c user.email=t@t commit -qm s
git -C "$src" -c protocol.file.allow=always submodule add -q "$sub" public >/dev/null 2>&1 && git -C "$src" -c user.name=t -c user.email=t@t commit -qm four
out=$(run "KEEP=n; BW_GH_USER=u; BW_GH_PAT=p; DT2_DIR='$T/dt2'; DT2_REPO_URL='$src'; git config --global protocol.file.allow always; _sync_repo")
chmod +x "$T/dt2/public/a.sh" 2>/dev/null
git -C "$src" -c user.name=t -c user.email=t@t commit -q --allow-empty -m five
out=$(run "KEEP=n; BW_GH_USER=u; BW_GH_PAT=p; DT2_DIR='$T/dt2'; DT2_REPO_URL='$src'; git config --global protocol.file.allow always; _sync_repo")
check "submodule 안 권한 변화는 무시하고 최신으로 맞춤" '[ "$(git -C "$T/dt2" log -1 --format=%s)" = five ]' "$out"
# submodule 폴더 이름이 바뀐 업데이트(_devtools2 2026-11-17: public/ → setup/)도 최신으로 맞추고 새 폴더를 채우는가
#   (옛 public/ 폴더는 남을 수 있음)
git -C "$src" -c protocol.file.allow=always submodule deinit -q -f public >/dev/null 2>&1
git -C "$src" rm -q -f public >/dev/null 2>&1 && rm -rf "$src/.git/modules/public"
git -C "$src" -c protocol.file.allow=always submodule add -q --name setup "$sub" setup >/dev/null 2>&1 \
    && git -C "$src" -c user.name=t -c user.email=t@t commit -qm six
out=$(run "KEEP=n; BW_GH_USER=u; BW_GH_PAT=p; DT2_DIR='$T/dt2'; DT2_REPO_URL='$src'; git config --global protocol.file.allow always; _sync_repo")
check "submodule 폴더 이름이 바뀐 업데이트도 최신으로 맞추고 새 폴더를 채움" '[ "$(git -C "$T/dt2" log -1 --format=%s)" = six ] && [ -f "$T/dt2/setup/a.sh" ]' "$out"
mkdir -p "$T/plain" && echo keep >"$T/plain/f"
out=$(run "KEEP=n; BW_GH_USER=u; BW_GH_PAT=p; DT2_DIR='$T/plain'; DT2_REPO_URL='$src'; _sync_repo")
check "Git 저장소가 아닌 폴더는 .bak 으로 옮기고 clone" '[ -d "$T/plain/.git" ] && ls -d "$T"/plain.bak.* >/dev/null 2>&1' "$out"

# 로그인에 쓴 임시 bw 를 설치 위치로 옮겨 3.install-cli-tools.sh 가 다시 받지 않게(실행 파일만, 이미 있으면 그대로)
mkdir -p "$T/w1/bin" "$T/bwdir" && printf '#!/bin/sh\necho 2026.1.0\n' >"$T/w1/bin/bw" && chmod 700 "$T/w1/bin/bw" && mkdir -p "$T/w1/bw-data"
out=$(run "WORK='$T/w1'; DT2_DIR='$T/bwdir'; _keep_bw_cli")
check "받아 둔 bw 를 modules/bitwarden 으로 옮김(로그인 정보는 안 옮김)" '[ -x "$T/bwdir/modules/bitwarden/bw" ] && [ ! -e "$T/bwdir/modules/bitwarden/bw-data" ]' "$out"
echo old >"$T/bwdir/modules/bitwarden/bw"
out=$(run "WORK='$T/w1'; DT2_DIR='$T/bwdir'; _keep_bw_cli")
check "이미 설치된 bw 는 덮어쓰지 않음" '[ "$(cat "$T/bwdir/modules/bitwarden/bw")" = old ]' "$out"

echo "▶ 4-1. 클립보드 복사 (copy_to_clipboard)"
# X11 세션처럼 wl-copy 는 깔려 있지만 실패하는 경우 — 실패를 성공으로 보지 않고 xclip 으로 넘어가야 합니다
mkdir -p "$T/clipbin"
printf '#!/bin/sh\necho "Failed to connect to a Wayland server" >&2\nexit 1\n' >"$T/clipbin/wl-copy"
printf '#!/bin/sh\ncat >"%s/clip.out"\n' "$T" >"$T/clipbin/xclip"
chmod +x "$T/clipbin/wl-copy" "$T/clipbin/xclip"
_clip() { PATH="$T/clipbin:/usr/bin:/bin" bash -c "source '$ROOT/lib/bw-lib'; IS_WSL=false; $1" 2>&1; }
rm -f "$T/clip.out"
out=$(_clip 'copy_to_clipboard "pw-1"; echo rc=$?')
check "wl-copy 실패 → xclip 으로 복사" 'grep -qx "rc=0" <<<"$out" && [ "$(cat "$T/clip.out" 2>/dev/null)" = pw-1 ]' "$out"
printf '#!/bin/sh\nexit 1\n' >"$T/clipbin/xclip"
out=$(_clip 'copy_to_clipboard "pw-2"; echo rc=$?')
check "모든 도구 실패 → 실패(1) 반환" 'grep -qx "rc=1" <<<"$out"' "$out"

echo "▶ 5. 정리 (_cleanup)"
# _devtools2 의 설치 Step 0 이 *.sh 를 실행 가능으로 바꾸므로, git 에 실행 비트 없이 들어가면 submodule 이 "고친 파일"로 보입니다
nonexec=$(cd "$ROOT" && git ls-files -s -- '*.sh' 2>/dev/null | awk '$1 != "100755" {print $4}')
check "*.sh 가 git 에 실행 비트(100755)로 기록됨" '[ -z "$nonexec" ]' "$nonexec"

check "DT2_SETUP_CLONE_ONLY=1 이면 설치 스크립트를 실행하지 않고 끝냄 (Windows 용)" \
    'grep -q "DT2_SETUP_CLONE_ONLY:-0}\" = 1 ]; then" "$ROOT/install.sh" && awk "/DT2_SETUP_CLONE_ONLY:-0/{f=1} f&&/return 0/{print \"OK\"; exit} f&&/exec bash/{exit}" "$ROOT/install.sh" | grep -q OK'

# wsl --list --running 은 내 배포판만 보여 주므로, 다른 Windows 계정 WSL(vmmemWSL)도 세어 묻고 그때 기본값은 N 이어야 합니다
upd=$(awk '/^# 5-1\./{f=1} f&&/Invoke-WslUpdate\)/{exit} f' "$ROOT/install.ps1")
check "wsl --update 전 다른 계정 WSL(vmmemWSL)이 켜져 있으면 경고하고 기본값 N 으로 물음" \
    'grep -q "Get-Process -Name vmmemWSL" <<<"$upd" && grep -q "\$otherWslVmCount -gt 0) {$" <<<"$upd" && grep -q "if (\$otherWslVmCount -gt 0) { \"N\" }" <<<"$upd"'

out=$(run "KEEP=n; _HAD_DT2_HOME=false; _make_work_dir; w=\$WORK; BW_GH_PAT=secret; _cleanup
[ -d \"\$w\" ] && echo LEFT; echo \"PAT=\${BW_GH_PAT:-}\"")
check "임시 폴더·PAT 변수 삭제" '! grep -q LEFT <<<"$out" && grep -qx "PAT=" <<<"$out"' "$out"

if [ "${DT2_TEST_NETWORK:-0}" = 1 ]; then
    echo "▶ 6. Bitwarden CLI 받기 (네트워크)"
    out=$(run "DT2_DIR='$T/none'; _make_work_dir; _prepare_bw && bw --version; _cleanup")
    check "GitHub 릴리스에서 받아 SHA-256 확인 후 실행됨" 'grep -Eq "^[0-9]+\.[0-9]+\.[0-9]+" <<<"$(tail -1 <<<"$out")"' "$out"
fi

echo "▶ 7. 조사 고르기(dt2_josa — s2-util appendJosa 와 같은 규칙, 영문은 읽은 소리로 어림)"
# C 로케일에서 불러도(설치 Step 0 은 한국어 로케일 전) 같은 결과여야 함
out=$(LC_ALL=C bash -c "source '$ROOT/lib/ui-lib'
for p in 'Orca|을' 'rclone|을를' 'Gradle|로' '총괄|로' '집|로' '포트 8080|이' '1|로' '3|로' \"'devers'|로\" '권한(sudo)|을' '[공지사항]|이' '‘수박’|을' '/var/opt/_devtools2|이' '책|와' '밥|이랑' '서울|에' '  Neovim  |을' 'JDK|가' 'SQL|로'; do
    printf '%s,' \"\$(dt2_josa \"\${p%|*}\" \"\${p##*|}\")\"
done" 2>&1)
want="Orca를,rclone을,Gradle로,총괄로,집으로,포트 8080이,1로,3으로,'devers'로,권한(sudo)을,[공지사항]이,‘수박’을,/var/opt/_devtools2가,책과,밥이랑,서울에,Neovim을,JDK가,SQL로,"
check "dt2_josa 결과" '[ "$out" = "$want" ]' "결과: $out"$'\n'"기대: $want"

echo "▶ 7-1. 설치 중 키 되비추기 끄기(DT2_TTY_QUIET) — 미리 누른 키가 답에 섞이지 않음"
if command -v python3 >/dev/null 2>&1; then
    out=$(ROOT="$ROOT" timeout 20 python3 -I - <<'PY' 2>&1
import os, pty, time, select
cmd = 'export DT2_TTY_QUIET=1; stty -echo; source "$ROOT/lib/ui-lib"; sleep 0.6; prompt_text v "질문"; echo "[v=$v]"'
pid, fd = pty.fork()
if pid == 0:
    os.execvp('bash', ['bash', '-c', cmd])
out = b''
def pump(t):
    global out
    end = time.time() + t
    while time.time() < end:
        if select.select([fd], [], [], 0.05)[0]:
            try: out += os.read(fd, 4096)
            except OSError: return
time.sleep(0.1); os.write(fd, b'\x1b[Czz')
pump(1.0); os.write(fd, b'hello\r'); pump(1.0)
os.waitpid(pid, 0)
print(out.decode('utf-8', 'replace').replace('\x1b', '^['))
PY
)
    check "미리 누른 키 버림·화면에 안 찍힘" '[[ "$out" == *"[v=hello]"* && "$out" != *"zz"* && "$out" != *"^[[C"* ]]' "$out"
else
    echo "  SKIP  python3 없음"
fi

echo "▶ 계정별 PAT 만료 갱신"
# 기본 PAT 는 유효하고 계정별 PAT(credentials-<계정>)만 만료 → 시작 스크립트가 갱신을 부탁하면 묻지 않고 갱신해야 함
#   (예전: bw_setup_github_auth 가 기본 PAT 만 보고 "다른 계정 PAT 로 바꾸시겠습니까? [y/N]" — 무인·N 이면 갱신 못 하고 끝남)
#   네트워크 없이: GitHub 확인·저장소 접근·Bitwarden 은 가짜 함수
OH="$T/ownerpat"; mkdir -p "$OH/home/.config/git" "$OH/run"
out=$(HOME="$OH/home" XDG_RUNTIME_DIR="$OH/run" GIT_CONFIG_NOSYSTEM=1 DT2_NONINTERACTIVE=1 bash -c "
set -u; unset XDG_CONFIG_HOME GITHUB_TOKEN
source '$ROOT/lib/ui-lib'; source '$ROOT/lib/bw-lib'; source '$ROOT/install.sh'
git config --global credential.helper store
printf 'https://me:%s@github.com\n' base_ok > \"\$HOME/.git-credentials\"
printf 'https://me:%s@github.com\n' owner_old > \"\$HOME/.config/git/credentials-acme\"
git config --global --add credential.https://github.com/acme.helper ''
git config --global --add credential.https://github.com/acme.helper \"store --file \\\"\$HOME/.config/git/credentials-acme\\\"\"
DT2_REPO_URL=https://github.com/acme/r.git
_check_repo_access() { [ \"\$2\" = owner_new ]; }
bw_github_token_check() { case \"\$1\" in owner_old) return 1;; *) echo me; return 0;; esac; }
bw_get_github_account() { BW_GH_USER=me BW_GH_EMAIL=me@x BW_GH_PAT=base_ok BW_GH_ITEM=i BW_GH_OWNER_PATS='acme=owner_new'; }
bw_setup_gh_auth() { :; }; _prepare_bw() { :; }
DT2_KEEP_ACCOUNT=y; _detect_account; _ask_keep_account
( _prepare_account ) >/dev/null 2>&1; echo \"rc=\$? \$(cat \"\$HOME/.config/git/credentials-acme\")\"
" 2>&1 | tail -n 1)
check "계정별 PAT 만 만료 → 묻지 않고 갱신" '[ "$out" = "rc=0 https://me:owner_new@github.com" ]' "$out"

echo ""
echo "▶ Windows 설치 폴더 권한·기존 가상 디스크 재등록 (install.ps1 — 정적 검사)"
# 설치 폴더를 이 계정 전용으로(상속 끊고 나·SYSTEM·Administrators — SID 로) 만드는가, 새 폴더를 만든 뒤와 재등록 전 모두
ps1="$ROOT/install.ps1"
ln_of() { grep -n -- "$1" "$ps1" | head -n 1 | cut -d: -f1; }
acl_fn=$(sed -n '/^function Set-Dt2PrivateFolderAcl/,/^}/p' "$ps1")
check "설치 폴더 권한: 상속 끊고 나(SID)·SYSTEM·Administrators 만" 'grep -q "/inheritance:r" <<<"$acl_fn" && grep -q "WindowsIdentity\]::GetCurrent().User.Value" <<<"$acl_fn" && grep -q "S-1-5-18" <<<"$acl_fn" && grep -q "S-1-5-32-544" <<<"$acl_fn"' "$acl_fn"
mk=$(ln_of 'New-Item -ItemType Directory -Path $wslInstallPath')
acl_mk=$(awk -v s="$mk" 'NR>s && /Set-Dt2PrivateFolderAcl \$wslInstallPath/ {print NR; exit}' "$ps1")
imp=$(ln_of '"--import `"$wslName`"')
check "새 설치: 폴더를 만든 뒤 wsl --import 전에 권한을 좁힘" '[ -n "$mk" ] && [ -n "$acl_mk" ] && [ -n "$imp" ] && [ "$acl_mk" -lt "$imp" ] && [ $((acl_mk - mk)) -lt 6 ]' "New-Item ${mk:-?} · 권한 ${acl_mk:-?} · import ${imp:-?}"
fw=$(ln_of 'Get-Dt2ForeignWriters @($wslInstallPath, $existingVhdx)')
ask=$(ln_of 'Prompt-Confirm "기존 가상 디스크를')
inp=$(ln_of 'wsl --import-in-place $wslName $existingVhdx')
acl_re=$(awk -v s="$ask" -v e="$inp" 'NR>s && NR<e && /Set-Dt2PrivateFolderAcl \$wslInstallPath/ {print NR; exit}' "$ps1")
check "재등록: 다른 사용자가 쓸 수 있었으면 묻기 전에 확인(기본 N), 등록 전에 권한을 좁힘" '[ -n "$fw" ] && [ -n "$ask" ] && [ "$fw" -lt "$ask" ] && grep -q "Prompt-Confirm \"기존 가상 디스크를.*\$reuseDefault" "$ps1" && [ -n "$acl_re" ]' "확인 ${fw:-?} · 질문 ${ask:-?} · 권한 ${acl_re:-?} · 등록 ${inp:-?}"
st=$(awk -v s="$inp" 'NR>s && /Get-Dt2DistroUserState/ {print NR; exit}' "$ps1")
skip=$(awk -v s="$inp" 'NR>s && /\$skipDownload = \$true/ {print NR; exit}' "$ps1")
check "재등록 뒤 기본 사용자(wsl.conf)를 확인하고 없으면 멈춤 — 사용자 계정 단계를 건너뛰기 전에" '[ -n "$st" ] && [ -n "$skip" ] && [ "$st" -lt "$skip" ] && sed -n "${st},${skip}p" "$ps1" | grep -q "Exit-WslSetup 1"' "확인 ${st:-?} · 건너뛰기 ${skip:-?}"

check "install.ps1 은 결정 파일을 줄 순서가 아니라 keep=·item= 머리말로 읽음" 'grep -q "StartsWith(.keep=.)" "$ROOT/install.ps1" && grep -q "StartsWith(.item=.)" "$ROOT/install.ps1" && ! grep -q "keepLines\[0\]" "$ROOT/install.ps1"'

# WSL 상태 판단 — 늦게 뜨는 WSL·방금 닫은 내 가상 머신·Windows 언어·32비트 PowerShell 에서 잘못 판단하지 않는가 (정적 검사)
check "wsl --version 이 5초 안에 안 끝나면 30초까지 한 번 더 기다림(늦게 뜬 WSL 을 미설치로 보지 않게)" 'grep -q "foreach (\$versionTimeout in @(5, 30))" "$ROOT/install.ps1"'
vm=$(sed -n '/\$otherWslVmCount = @(Get-Process -Name vmmemWSL/,/\$otherWslVmCount--/p' "$ROOT/install.ps1")
check "실행 중인 내 배포판이 없으면 남은 내 가상 머신을 끄고 다른 계정 WSL 을 다시 셈" 'grep -q "runningDistros.Count -eq 0" <<<"$vm" && grep -q "wsl.exe --shutdown" <<<"$vm"' "$vm"
b32=$(grep -n "Is64BitProcess" "$ROOT/install.ps1" | head -n 1 | cut -d: -f1); adm=$(grep -n '^\$isAdmin = ' "$ROOT/install.ps1" | head -n 1 | cut -d: -f1)
check "32비트 PowerShell 이면 관리자 승격 전에 안내하고 멈춤" '[ -n "$b32" ] && [ -n "$adm" ] && [ "$b32" -lt "$adm" ]' "32비트 ${b32:-?} · 승격 ${adm:-?}"
run_fn=$(sed -n '/^function Get-Dt2WslDistroNames/,/^}/p; /^function Test-WslDistroRunning/,/^}/p' "$ROOT/lib/ui.ps1")
check "배포판 실행 여부는 상태 글자(Running)가 아니라 실행 중 이름 목록으로 판단(Windows 언어와 무관)" 'grep -q -- "wsl.exe --list --running --quiet" <<<"$run_fn" && grep -q "Get-Dt2WslDistroNames -Running" <<<"$run_fn" && ! grep -q "Running'"'"'" <<<"$run_fn"' "$run_fn"
# 이번 실행이 정한 커밋·계정 답이 창에 남지 않는가 / 승격·안내로 끝나는 자리보다 뒤에서 빠른 편집을 끄는가
qe=$(grep -n '^Disable-ConsoleQuickEdit' "$ROOT/install.ps1" | cut -d: -f1); cf=$(grep -n '^if (-not (Confirm-ElevatedUserMatchesDesktop))' "$ROOT/install.ps1" | cut -d: -f1)
check "같은 창에서 다시 실행해도 지난번 커밋·계정 답을 쓰지 않고, 안내로 끝날 때 마우스 선택이 꺼진 채 남지 않음" '! grep -q "env:DT2_SETUP_REF = " "$ROOT/install.ps1" && grep -q "SetEnvironmentVariable(\$_name, \$_envBefore" "$ROOT/install.ps1" && [ "$cf" -lt "$qe" ]' "확인 ${cf:-?}행 · 끄기 ${qe:-?}행"

echo ""
echo "▶ Bitwarden PAT 로 clone·저장된 PAT 확인 (bw_git_clone·bw_setup_github_auth)"
# clone 은 이 PC 의 자격 증명 도우미를 끄고 Bitwarden PAT(환경 변수를 읽는 도우미)만 써야 함 — 도우미가 먼저 쓰이면 저장된 만료·다른 계정 PAT 로 실패하고,
#   성공하면 git 이 PAT 를 도우미에 저장해 "저장하시겠습니까?" 의 N 이 소용없었음. 가짜 git 으로 넘긴 인수를 보고,
#   넘긴 도우미로 진짜 git 이 PAT 를 얻는지도 봄(PAT 는 인수에 없어야 함).
mkdir -p "$T/fakegit"
cat > "$T/fakegit/git" <<EOF
#!/bin/sh
printf '%s\n' "\$*" >> "$T/fakegit/log"
[ "\$1 \$2 \$3" = "-c credential.helper= -c" ] || exit 0
printf 'protocol=https\nhost=github.com\n\n' | "$(command -v git)" "\$1" "\$2" "\$3" "\$4" credential fill >"$T/fakegit/cred" 2>&1
exit 0
EOF
chmod +x "$T/fakegit/git"
out=$(PATH="$T/fakegit:$PATH" run "BW_SESSION=x
bw_find_item_live() { printf 'me\tme@x\tx\tPAT1\t\n'; }
bw_save_git_credentials() { :; }; bw_setup_gh_auth() { :; }; bw_setup_git_config() { :; }
bw_git_clone https://github.com/acme/r.git '$T/clone-out' >/dev/null; echo rc=\$?")
check "bw_git_clone → 이 PC 의 자격 증명 도우미를 끄고 clone" 'grep -q "rc=0" <<<"$out" && grep -q -- "-c credential.helper= -c credential.helper=!f.* clone https://github.com/acme/r.git" "$T/fakegit/log"' "$out $(cat "$T/fakegit/log" 2>&1)"
check "bw_git_clone → 도우미가 PAT 를 넘기고, 명령 인자에는 PAT 가 없음" 'grep -qx "username=me" "$T/fakegit/cred" && grep -qx "password=PAT1" "$T/fakegit/cred" && ! grep -q PAT1 "$T/fakegit/log"' "$(cat "$T/fakegit/cred" "$T/fakegit/log" 2>&1)"

# SSH 주소: PAT 를 쓰지 않으므로 Bitwarden 항목을 묻지 않고 그대로 clone 하며, PAT 를 저장하지 않음
#   (예전에는 ~/.git-credentials 에 https://me:<PAT>@git@github.com:acme 를 저장하고 "저장되었습니다" 라고 했음 — 실측)
out=$(run 'for u in https://github.com/a/r.git https://u:p@h.example:8443/a/r http://h git@github.com:a/r.git ssh://git@github.com/a/r /srv/r.git ""; do printf "[%s]" "$(bw_repo_http_host "$u")"; done')
check "저장소 주소의 호스트: http(s) 만(이름·PAT 는 떼고 포트는 둠), SSH·로컬 경로는 빈 값" '[ "$out" = "[github.com][h.example:8443][h][][][][]" ]' "$out"
rm -f "$T/fakegit/log"; mkdir -p "$T/h-ssh"
out=$(HOME="$T/h-ssh" PATH="$T/fakegit:$PATH" GIT_CONFIG_NOSYSTEM=1 DT2_NONINTERACTIVE=1 bash -c "
source '$ROOT/lib/ui-lib'; source '$ROOT/lib/bw-lib'; unset BW_SESSION
bw_find_item_live() { echo BW-OPENED >&2; return 1; }; bw_setup_gh_auth() { echo GH-LOGIN; }
bw_git_clone_with_fallback git@github.com:acme/r.git '$T/clone-ssh'; echo rc=\$?
bw_save_git_credentials git@github.com:acme/r.git PAT1 me" 2>&1)
check "SSH 주소 clone → Bitwarden·gh·PAT 저장 없이 git clone 만" 'grep -q "rc=0" <<<"$out" && ! grep -qE "BW-OPENED|GH-LOGIN|항목 이름" <<<"$out" && grep -qx "clone git@github.com:acme/r.git $T/clone-ssh" "$T/fakegit/log" && [ ! -e "$T/h-ssh/.git-credentials" ]' "$out $(cat "$T/fakegit/log" 2>&1)"

# 볼트 데이터를 다루는 파이썬이 현재 폴더·/tmp 의 json.py 를 대신 실행하지 않는가(python3 -I)
mkdir -p "$T/evil"; echo 'open("'"$T"'/evil/ran", "w").write("x")' > "$T/evil/json.py"
out=$(cd "$T/evil" && run "_bw_search_raw() { printf '[{\"name\":\"it\",\"fields\":[{\"name\":\"PAT\",\"value\":\"v1\"}]}]'; }; bw_get_fields it PAT")
noiso=$(grep -vE '^[[:space:]]*#' "$ROOT/lib/bw-lib" | grep -E '\bpython3 ' | grep -vE 'python3 -I ')
check "bw-lib 의 파이썬은 모두 격리 모드(-I) — 현재 폴더·/tmp 의 json.py 가 실행되지 않음" '[ -z "$noiso" ] && [ ! -e "$T/evil/ran" ] && grep -q v1 <<<"$out"' "$noiso / $out"

# ~/.git-credentials 에 줄은 있지만 git 이 읽지 못하면(도우미가 store 가 아님) "유효한 PAT" 로 보지 않고 Bitwarden 으로 설정
mkdir -p "$T/h-unread"
echo "https://me:old@github.com" > "$T/h-unread/.git-credentials"
out=$(HOME="$T/h-unread" XDG_CONFIG_HOME="$T/h-unread/.config" GIT_CONFIG_NOSYSTEM=1 DT2_NONINTERACTIVE=1 bash -c "
source '$ROOT/lib/ui-lib'; source '$ROOT/lib/bw-lib'
bw_github_token_check() { echo me; return 0; }
bw_get_github_account() { echo BW-OPENED; return 1; }
bw_setup_github_auth; echo rc=\$?" 2>&1)
check "저장된 PAT 를 읽지 못함 → 유효로 안내하지 않고 Bitwarden 으로(실패는 실패로)" 'grep -q "읽지 못합니다" <<<"$out" && grep -q BW-OPENED <<<"$out" && grep -q "rc=1" <<<"$out" && ! grep -q "유효한 GitHub PAT" <<<"$out"' "$out"

# 만료된 계정별 PAT(credentials-<계정>) 갱신: Bitwarden 에 PAT_<계정> 이 없거나 그것도 만료면 실패(1), 있으면 새 PAT 로 교체
owner_renew() {
    rm -rf "$T/h-owner"; mkdir -p "$T/h-owner/.config/git"
    echo "https://me:base_ok@github.com" > "$T/h-owner/.git-credentials"
    echo "https://me:owner_old@github.com" > "$T/h-owner/.config/git/credentials-acme"
    HOME="$T/h-owner" XDG_CONFIG_HOME="$T/h-owner/.config" GIT_CONFIG_NOSYSTEM=1 DT2_NONINTERACTIVE=1 bash -c "
git config --global credential.helper store; git config --global user.name me
git config --global --add credential.https://github.com/acme.helper ''
git config --global --add credential.https://github.com/acme.helper \"store --file \\\"\$HOME/.config/git/credentials-acme\\\"\"
source '$ROOT/lib/ui-lib'; source '$ROOT/lib/bw-lib'
bw_github_token_check() { case \"\$1\" in *_old|*_exp) return 1;; *) echo me; return 0;; esac; }
bw_get_github_account() { BW_GH_USER=me BW_GH_EMAIL=me@x BW_GH_PAT=base_ok BW_GH_ITEM=i BW_GH_OWNER_PATS='$1'; }
bw_setup_gh_auth() { :; }
bw_setup_github_auth >/dev/null 2>&1; echo \"rc=\$? \$(cat \"\$HOME/.config/git/credentials-acme\")\"" 2>&1 | tail -n 1
}
out=$(owner_renew "")
check "계정별 PAT 만료 + Bitwarden 에 PAT_<계정> 없음 → 실패(갱신했다고 하지 않음)" '[ "$out" = "rc=1 https://me:owner_old@github.com" ]' "$out"
out=$(owner_renew "acme=owner_exp")
check "계정별 PAT 만료 + Bitwarden 의 PAT_<계정> 도 만료 → 실패" '[ "$out" = "rc=1 https://me:owner_old@github.com" ]' "$out"
out=$(owner_renew "acme=owner_new")
check "계정별 PAT 만료 + Bitwarden 의 새 PAT_<계정> → 교체" '[ "$out" = "rc=0 https://me:owner_new@github.com" ]' "$out"

# 세션 오류 때 세션 파일은 이 프로세스가 쓴 세션일 때만 지움 — 다른 터미널이 새로 잠금 해제해 써 둔 파일은 남김
sess_drop() {
    run "_BW_SESSION_FILE='$T/sess-file'; echo new-key > \"\$_BW_SESSION_FILE\"
bw() { echo 'Vault is locked.' >&2; return 1; }
BW_SESSION='$1' bw_find_item_live x >/dev/null 2>&1; [ -e \"\$_BW_SESSION_FILE\" ] && echo KEPT || echo DROPPED"
}
out=$(sess_drop old-key)
check "옛 세션으로 실패 → 다른 터미널이 쓴 새 세션 파일은 남김" '[ "$(tail -n 1 <<<"$out")" = KEPT ]' "$out"
out=$(sess_drop new-key)
check "파일과 같은 세션으로 실패 → 세션 파일 지움" '[ "$(tail -n 1 <<<"$out")" = DROPPED ]' "$out"

echo ""
echo "▶ 비밀값 복사 — Win+V 기록이 켜져 있을 때만 기록 제외 복사 (copy_secret_to_clipboard)"
# 꺼짐(0x0)으로 확인될 때만 일반 복사(빠름), 켜짐·값 없음·읽기 실패는 기록 제외 복사(PowerShell).
#   가짜 reg.exe·powershell.exe·clip.exe 로 — 복사 함수가 도구 출력을 버리므로 어느 쪽이 불렸는지는 파일에 기록
clip_mode() {
    run "IS_WSL=true
$1
powershell.exe() { cat >/dev/null; echo PS-COPY >>'$T/clip.log'; }
clip.exe() { cat >/dev/null; echo CLIP-COPY >>'$T/clip.log'; }
copy_secret_to_clipboard secret-value"
    cat "$T/clip.log" 2>/dev/null; rm -f "$T/clip.log"
}
out=$(clip_mode "reg.exe() { printf '    EnableClipboardHistory    REG_DWORD    0x0\r\n'; }")
check "Win+V 기록 꺼짐 → PowerShell 없이 일반 복사" 'grep -q CLIP-COPY <<<"$out" && ! grep -q PS-COPY <<<"$out"' "$out"
out=$(clip_mode "reg.exe() { printf '    EnableClipboardHistory    REG_DWORD    0x1\r\n'; }")
check "Win+V 기록 켜짐 → 기록 제외 복사(PowerShell)" 'grep -q PS-COPY <<<"$out" && ! grep -q CLIP-COPY <<<"$out"' "$out"
out=$(clip_mode "reg.exe() { return 1; }")
check "설정을 읽지 못함 → 기록 제외 복사(안전한 쪽)" 'grep -q PS-COPY <<<"$out"' "$out"

# 리눅스: Wayland + --sensitive 지원 wl-copy 일 때만 비밀값 표시, 그 밖(옛 wl-copy·데스크톱 없는 서버)은 예전 그대로
lnx_clip() {
    run "IS_WSL=false
$1
copy_secret_to_clipboard secret-value; echo rc=\$?"
    cat "$T/clip.log" 2>/dev/null; rm -f "$T/clip.log"
}
#   xclip·xsel 도 가짜로 — 진짜 도구로 넘어가 이 PC 의 클립보드를 건드리지 않게
fake_wl() { echo "wl-copy() { if [ \"\${1:-}\" = --help ]; then echo '$1'; return 0; fi; cat >/dev/null; echo \"WL \$*\" >>'$T/clip.log'; }
xclip() { cat >/dev/null; echo XCLIP >>'$T/clip.log'; }; xsel() { cat >/dev/null; echo XSEL >>'$T/clip.log'; }"; }
out=$(lnx_clip "WAYLAND_DISPLAY=wayland-0; $(fake_wl '  -o, --sensitive   Hint that the data is sensitive')")
check "리눅스 Wayland + wl-copy 2.3.0 이상 → --sensitive(비밀값 표시)로 복사" 'grep -q "^WL --sensitive$" <<<"$out" && grep -q rc=0 <<<"$out"' "$out"
out=$(lnx_clip "WAYLAND_DISPLAY=wayland-0; $(fake_wl '  -t, --type mime/type')")
check "리눅스 옛 wl-copy(--sensitive 없음) → 예전처럼 일반 복사" 'grep -q "^WL $" <<<"$out" && ! grep -q -- --sensitive <<<"$out" && grep -q rc=0 <<<"$out"' "$out"
out=$(lnx_clip "unset WAYLAND_DISPLAY; $(fake_wl '  -o, --sensitive')")
check "리눅스 데스크톱 없음(WAYLAND_DISPLAY 없음) → --sensitive 를 시도하지 않음" '! grep -q -- --sensitive <<<"$out"' "$out"

echo ""
echo "▶ 내려받기 실패 이유 표시 (download_with_progress)"
# curl 의 실패 이유("curl: (6) …")가 진행 막대 처리에 버려지지 않고 오류 출력에 남는가 — 가짜 curl 로 네트워크 없이
mkdir -p "$T/fakecurl"
printf '#!/bin/sh\necho "curl: (6) Could not resolve host: example.invalid" >&2\nexit 6\n' > "$T/fakecurl/curl"
chmod +x "$T/fakecurl/curl"
out=$(PATH="$T/fakecurl:$PATH" bash -c "source '$ROOT/lib/ui-lib'; download_with_progress https://example.invalid/x '$T/dl.bin' 시험 2>&1 >/dev/null; echo rc=\$?")
check "받기 실패 → 종료 코드 그대로, curl 의 실패 이유를 오류 출력에 표시" 'grep -q "Could not resolve host" <<<"$out" && grep -q "rc=6" <<<"$out"' "$out"
# 받던 중에 끊기면(진행률과 이유가 한 줄로 붙어 나옴) 다시 받고, 이유를 보여 주는가. 끊긴 것이 아닌 실패(404 등)는 다시 받지 않음
printf '#!/bin/sh\necho x >>"%s"\n[ "$(wc -l <"%s")" -gt 2 ] && exit 0\nprintf "##  69.5%%%%curl: (56) Recv failure\\n" >&2\nexit 56\n' "$T/dl.n" "$T/dl.n" > "$T/fakecurl/curl"
out=$(PATH="$T/fakecurl:$PATH" bash -c "source '$ROOT/lib/ui-lib'; sleep() { :; }; download_with_progress https://example.invalid/x '$T/dl.bin' 시험 2>&1 >/dev/null; echo rc=\$?")
check "받던 중 끊김 → 다시 받아 성공, 끊긴 이유를 표시" 'grep -q "curl: (56) Recv failure" <<<"$out" && grep -q "rc=0" <<<"$out" && [ "$(wc -l <"$T/dl.n")" = 3 ]' "$out"

# bw-lib 의 임시 폴더(DT2_TMP): 단독 실행(명령 팔레트)에서만 정하고, 설치 흐름(ui-lib 을 먼저 불러옴)에서는 정하지 않음
#   정하면 설치 단계가 끝나고 지우는 자기 임시 폴더 대신 ~/.devtools2/tmp 를 써서 받은 파일이 남음
out=$(env -u DT2_TMP HOME="$T/tmphome" bash -c "source '$ROOT/lib/ui-lib'; source '$ROOT/lib/bw-lib'; echo \"설치=[\${DT2_TMP:-}]\"" 2>&1
    env -u DT2_TMP HOME="$T/tmphome" bash -c "source '$ROOT/lib/bw-lib'; echo \"단독=[\$DT2_TMP]\"" 2>&1)
check "bw-lib 은 설치 중에 DT2_TMP 를 정하지 않고, 단독 실행이면 ~/.devtools2/tmp 로 정함" 'grep -qxF "설치=[]" <<<"$out" && grep -qxF "단독=[$T/tmphome/.devtools2/tmp]" <<<"$out"' "$out"

echo ""
echo "▶ 줄바꿈이 사라진 SSH 개인 키 되돌리기 (bw_ssh_key_normalize)"
# 키는 그때그때 만든다. 줄바꿈이 공백으로 바뀐 값·아예 사라진 값·그대로인 값·CRLF 값이 모두 원래 글과 같아야 함
#   (암호 걸린 예전 PEM 키는 Proc-Type·DEK-Info 머리말과 빈 줄까지)
mkdir -p "$T/keys"
openssl ecparam -name secp521r1 -genkey -noout -out "$T/keys/ec" 2>/dev/null
openssl genrsa -traditional -out "$T/keys/rsa" 2048 2>/dev/null || openssl genrsa -out "$T/keys/rsa" 2048 2>/dev/null
openssl ec -in "$T/keys/ec" -aes128 -passout pass:t1 -out "$T/keys/ec-aes128" 2>/dev/null
openssl ec -in "$T/keys/ec" -des3 -passout pass:t1 -out "$T/keys/ec-des3" 2>/dev/null
openssl rsa -in "$T/keys/rsa" -aes256 -traditional -passout pass:t1 -out "$T/keys/rsa-aes256" 2>/dev/null \
    || openssl rsa -in "$T/keys/rsa" -aes256 -passout pass:t1 -out "$T/keys/rsa-aes256" 2>/dev/null
openssl pkcs8 -topk8 -in "$T/keys/ec" -passout pass:t1 -out "$T/keys/pkcs8-enc" 2>/dev/null
ssh-keygen -q -t ed25519 -N t1 -f "$T/keys/openssh-enc" </dev/null
rm -f "$T/keys/openssh-enc.pub"
out=$(run 'for k in "$HOME"/../keys/*; do
    w=$(cat "$k"); n=${k##*/}
    [ "$(tr "\n" " " <"$k" | bw_ssh_key_normalize)" = "$w" ] || echo "$n 공백"
    [ "$(tr -d "\n" <"$k" | bw_ssh_key_normalize)" = "$w" ] || echo "$n 붙음"
    [ "$(bw_ssh_key_normalize <"$k")" = "$w" ] || echo "$n 그대로"
    [ "$(sed "s/$/\r/" "$k" | bw_ssh_key_normalize)" = "$w" ] || echo "$n CRLF"
done; echo "키 $(ls "$HOME/../keys" | wc -l) 머리말 $(grep -l "^DEK-Info" "$HOME"/../keys/* | wc -l)"')
check "암호 걸린 PEM(AES·3DES)·암호 없는 PEM·PKCS8·OpenSSH 키가 모두 원래 줄 형식으로 돌아오는가" '[ "$out" = "키 7 머리말 3" ]' "$out"

echo ""
echo "결과: 통과 $PASS, 실패 $FAIL"
[ "$FAIL" -eq 0 ]
