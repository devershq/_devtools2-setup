# ==============================================================================
# ui.ps1 — DevTools2 Windows 공용 함수 (출력·질문·스피너·다운로드·빠른 편집·관리자 승격·WSL 경로)
# ==============================================================================
# 원본은 이 저장소(_devtools2-setup) 하나입니다.
#   - 시작 스크립트(install.ps1): 같은 커밋의 이 파일을 받아 씀
#   - _devtools2 의 scripts/windows/dev-env/_common.ps1: submodule(setup/)의 이 파일을 불러 씀
# 사용법 (PS 5.1 은 NoBOM UTF-8 파일을 CP949 로 읽으므로, UTF-8 로 읽어 메모리에서 실행):
#   . ([scriptblock]::Create([System.IO.File]::ReadAllText($path, [System.Text.UTF8Encoding]::new($false))))
# ⚠️ 공개 저장소입니다. 회사·고객 정보, 접속 주소, 비밀값을 넣지 마십시오.
# ==============================================================================

# TLS 1.2 켜기: 업데이트가 덜 된 Windows 10 의 PS 5.1 은 기본값에 TLS 1.2 가 없어 GitHub HTTPS(버전 조회·AutoHotkey 등
# 내려받기)가 실패할 수 있다. 기존 값에 더하기만 하므로 이미 켜진 프로토콜은 그대로 둔다.
try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch {}

# ==============================================================================
# 전역 공통 점자 스피너 프레임 (Braille Spinner Frames)
# Linux _common.sh 의 _spinner_frames 와 100% 동일한 유니코드 점자 프레임을 공유합니다.
# ==============================================================================
$global:DT2_SPINNER_FRAMES = @('⠋', '⠙', '⠹', '⠸', '⠼', '⠴', '⠦', '⠧', '⠇', '⠏')

# 하위 스크립트로 실행 중인지 — 마스터(setup-devtools2-wsl.ps1)가 Invoke-Dt2LocalScript -Nested 로 부르는 동안 참.
#   이때 하위 스크립트의 큰 배너(=====)·"[Step N]" 번호는 마스터의 단계 번호와 섞이므로 짧은 소제목으로 바꿔 씁니다
#   (예전: "[Step 4] → (1/4) AutoHotkey → [Step 1] WSL 배포판 감지 → [Step 2] …").
function Test-Dt2Nested { return [bool]$global:DT2_NESTED }

# ── 조사 고르기 ──────────────────────────────────────────────────────────────
# 사용법: Get-Dt2Josa <낱말> <조사>  → 낱말 + 알맞은 조사 (예: "$(Get-Dt2Josa 'Orca' '을')" → "Orca를")
# 메시지의 "X 을(를)" 처럼 두 조사를 함께 쓰지 않게 합니다. 규칙은 리눅스 dt2_josa(lib/ui-lib)와 같습니다
# (s2-util S2StringUtil.appendJosa 와 같고, 영문만 읽은 소리로 어림).
#   ● 조사는 짝 중 하나만 주면 됨('을'·'를' 어느 쪽이든). 예전 짝 표기('을를'·'이가'·'은는')도 받음.
#     을/를 · 이/가 · 은/는 · 과/와 · 으로/로 · 이나/나 · 이란/란 · 아/야 · 이어/여 · 이에/예 · 이며/며 · 이든/든 · 이라/라 · 이랑/랑
#     목록에 없는 조사(에·의·도 등)는 그대로 붙임
#   ● 으로/로: ㄹ 받침이면 '로'(1·7·8 도)
#   ● 따옴표로 끝나면 따옴표 안, 괄호로 끝나면 괄호 앞 낱말(앞이 비었으면 안쪽)로 판단
#   ● 한글: 받침으로 정확히 / 숫자: 한국어 읽기(0 영·1 일·3 삼·6 육·7 칠·8 팔 은 받침 있음)
#   ● 영문: 읽은 소리로 어림 — 끝 글자 l·m·n·b·c·k·p·t(끝 e 앞이 l·m·n 이면 그 글자)면 받침 있음(l 은 ㄹ),
#     대문자 약어(두 글자 이상)는 알파벳 이름으로 — L·M·N·R 만 받침(L·R 은 ㄹ)
function Get-Dt2Josa([string]$Word, [string]$Pair) {
    if ([string]::IsNullOrWhiteSpace($Word) -or [string]::IsNullOrEmpty($Pair)) { return $Word }
    $t = $Word.Trim()
    $j = $Pair
    switch ($j) { '을를' { $j = '을' } '이가' { $j = '이' } '은는' { $j = '은' } '과와' { $j = '과' } '와과' { $j = '과' } '으로로' { $j = '으로' } }
    $rules = @(
        @('을','를'), @('이','가'), @('은','는'), @('과','와'), @('으로','로'), @('이나','나'), @('이란','란'),
        @('아','야'), @('이어','여'), @('이에','예'), @('이며','며'), @('이든','든'), @('이라','라'), @('이랑','랑')
    )
    $rule = $null
    foreach ($r in $rules) { if ($j -ceq $r[0] -or $j -ceq $r[1]) { $rule = $r; break } }
    if ($null -eq $rule) { return $t + $j }
    $rieulRule = ($rule[0] -ceq '으로')

    # 판단할 부분: 따옴표면 안쪽 우선, 괄호면 앞말 우선, 아니면 낱말 전체
    $seg = $t
    $pre = $t.Substring(0, $t.Length - 1)
    $last = [string]$t[$t.Length - 1]
    $quote = $false
    $opens = ''
    $ldq = [string][char]0x201C; $rdq = [string][char]0x201D; $lsq = [string][char]0x2018; $rsq = [string][char]0x2019
    if ($last -ceq '"' -or $last -ceq $rdq) { $quote = $true; $opens = '"' + $ldq }
    elseif ($last -ceq "'" -or $last -ceq $rsq) { $quote = $true; $opens = "'" + $lsq }
    elseif ($last -ceq '」') { $quote = $true; $opens = '「' }
    elseif ($last -ceq '』') { $quote = $true; $opens = '『' }
    elseif ($last -ceq '〉') { $quote = $true; $opens = '〈' }
    elseif ($last -ceq '>') { $quote = $true; $opens = '<' }
    elseif ($last -ceq '》') { $quote = $true; $opens = '《' }
    elseif ($last -ceq ')' -or $last -ceq '）') { $opens = '(（' }
    elseif ($last -ceq ']' -or $last -ceq '］') { $opens = '[［' }
    elseif ($last -ceq '}' -or $last -ceq '｝') { $opens = '{｛' }
    elseif ($last -ceq '】') { $opens = '【' }
    elseif ($last -ceq '〕') { $opens = '〔' }
    if ($opens.Length -gt 0) {
        $idx = -1
        foreach ($o in $opens.ToCharArray()) { $k = $pre.LastIndexOf($o); if ($k -gt $idx) { $idx = $k } }
        if ($idx -ge 0) {
            $in = $pre.Substring($idx + 1).Trim()
            $bf = $pre.Substring(0, $idx).Trim()
            if ($quote) {
                if ($in.Length -gt 0) { $seg = $in } elseif ($bf.Length -gt 0) { $seg = $bf }
            } else {
                if ($bf.Length -gt 0) { $seg = $bf } elseif ($in.Length -gt 0) { $seg = $in }
            }
        }
    }

    $has = $false
    $rieul = $false
    $c = $seg[$seg.Length - 1]
    $code = [int]$c
    if ($code -ge 0xAC00 -and $code -le 0xD7A3) {
        $jong = ($code - 0xAC00) % 28
        $has = ($jong -ne 0)
        $rieul = ($jong -eq 8)
    } elseif ($code -ge 0x30 -and $code -le 0x39) {
        $has = '013678'.Contains([string]$c)
        $rieul = '178'.Contains([string]$c)
    } elseif (($code -ge 0x41 -and $code -le 0x5A) -or ($code -ge 0x61 -and $code -le 0x7A)) {
        $tail = ''
        if ($seg -cmatch '([A-Za-z]+)$') { $tail = $Matches[1] }
        if ($tail.Length -ge 2 -and $tail -ceq $tail.ToUpper()) {
            # 대문자 약어(JDK·SQL·API)는 알파벳 이름으로 읽음
            $has = 'LMNR'.Contains([string]$c)
            $rieul = 'LR'.Contains([string]$c)
        } else {
            $lc = $seg.ToLower()
            $ch = [string]$lc[$lc.Length - 1]
            if ($ch -eq 'e' -and $lc.Length -ge 2 -and 'lmn'.Contains([string]$lc[$lc.Length - 2])) { $ch = [string]$lc[$lc.Length - 2] }
            $has = 'lmnbckpt'.Contains($ch)
            $rieul = ($ch -eq 'l')
        }
    }
    if ($has -and -not ($rieulRule -and $rieul)) { return $t + $rule[0] }
    return $t + $rule[1]
}

# 하위 스크립트의 배너 구분선 — 단독 실행이면 "=====", 마스터 안(-Nested)이면 출력하지 않음
function Write-Dt2Rule {
    param([string]$Color = 'DarkCyan')
    if (-not (Test-Dt2Nested)) {
        Write-Host "===========================================================================" -ForegroundColor $Color
    }
}

function Write-Step {
    param([string]$Message)
    if (Test-Dt2Nested) {
        # 마스터 안: "[Step N] " 번호를 떼고 한 줄 소제목으로
        Write-Host ("  · " + ($Message -replace '^\s*\[Step [^\]]*\]\s*', '')) -ForegroundColor Cyan
        return
    }
    Write-Host ""
    Write-Host "===========================================================================" -ForegroundColor DarkGray
    Write-Host " $Message" -ForegroundColor Cyan
    Write-Host "===========================================================================" -ForegroundColor DarkGray
}

function Write-SubStep {
    param([string]$Message)
    Write-Host ""
    Write-Host "---------------------------------------------------------------------------" -ForegroundColor DarkGray
    Write-Host "  $Message" -ForegroundColor Cyan
}

function Write-Success {
    param([string]$Message)
    Write-Host "[성공] $Message" -ForegroundColor Green
}

function Write-Skip {
    param([string]$Message)
    Write-Host "[건너뜀] $Message" -ForegroundColor Yellow
}

function Write-Info {
    param([string]$Message)
    Write-Host "[정보] $Message" -ForegroundColor White
}

function Write-Warn {
    param([string]$Message)
    Write-Host "[경고] $Message" -ForegroundColor Yellow
}

function Write-Fail {
    param([string]$Message)
    Write-Host "[오류] $Message" -ForegroundColor Red
}

# 질문 제목 줄 (바로 뒤에 Write-Info 로 설명, Prompt-Confirm 으로 답을 받는 형태) — bash 쪽 print_question 과 같은 청록색
# ⚠️ 예전에는 0.setup-wsl.ps1 이 이 함수를 부르기만 하고 정의가 없어, .wslconfig 미러링·WSL 메모리 상한 질문에서
#    "'Write-Question' 용어가 ... 인식되지 않습니다" 로 멈췄습니다(테스트 2-3 이 정의 없는 함수 호출을 검사).
function Write-Question {
    param([string]$Message)
    Write-Host $Message -ForegroundColor Cyan
}

# 미리 눌린 키 버리기 — 질문을 읽기 직전에 부릅니다(질문 함수 Read-Dt2Input·Prompt-Password·Pause-Script 가 모두 부름).
#   Windows 콘솔은 입력을 읽지 않는 동안 누른 키를 화면에 찍지 않고 모아 두었다가 다음 Read-Host 의 답으로 넣습니다
#   — winget 설치처럼 오래 걸리는 단계에서 무심코 누른 키·Enter 로 다음 질문이 저절로 넘어갈 수 있어 버립니다(bash 는 ui-lib 의 dt2_tty_flush_input).
#   입력이 파이프·파일로 들어오면(무인 실행) 미리 넣은 답이므로 건드리지 않습니다. 콘솔이 아닌 호스트(ISE 등)는 실패를 무시합니다.
#   새 질문도 이 파일의 질문 함수로 만들면 자동으로 적용됩니다(Read-Host 를 직접 쓰지 않기 — tests/run-all-tests 8-19).
function Clear-Dt2PendingInput {
    try {
        if (-not [Console]::IsInputRedirected) { $Host.UI.RawUI.FlushInputBuffer() }
    } catch { }
}

function Pause-Script {
    # 기본 메시지: 이 함수를 부르는 호출부는 대부분 곧이어 exit 하는 상황이라
    # "계속하려면"이 아니라 "종료합니다"가 정확합니다(0.setup-wsl.ps1에서 실측 확인 —
    # 8곳 호출부 전부 Pause-Script 바로 다음 줄이 exit였음). 정말로 스크립트를 계속
    # 진행해야 하는 드문 호출부가 있다면 그때만 -Message 로 다른 문구를 넘기면 됩니다.
    param([string]$Message = "엔터(Enter) 키를 누르면 종료합니다")
    Write-Host ""
    Write-Host "👉 ${Message}: " -ForegroundColor Yellow -NoNewline
    Clear-Dt2PendingInput
    [void][System.Console]::ReadLine()
}

# Yes/No 대화형 확인 프롬프트 공용 헬퍼 (bash _common.sh 의 prompt_confirm 대응)
# 사용법: if (Prompt-Confirm "👉 AutoHotKey를 설치하시겠습니까?" "Y") { ... }
function Prompt-Confirm {
    param(
        [string]$Message,
        [string]$Default = "N"
    )
    if ($env:DT2_NONINTERACTIVE -eq "1") {
        Write-Info "비대화형 모드: $Message → 기본값($Default) 자동 선택"
        return ($Default -eq "Y" -or $Default -eq "y")
    }
    Write-Host ""
    if ($Default -eq "Y" -or $Default -eq "y") {
        Write-Host "$Message [" -ForegroundColor Yellow -NoNewline
        Write-Host "Y" -ForegroundColor Green -NoNewline
        Write-Host "/n]: " -ForegroundColor Yellow -NoNewline
        $ans = Read-Dt2Input
        if ([string]::IsNullOrWhiteSpace($ans)) { return $true }
        return (Test-YesAnswer $ans)
    } else {
        Write-Host "$Message [y/" -ForegroundColor Yellow -NoNewline
        Write-Host "N" -ForegroundColor Green -NoNewline
        Write-Host "]: " -ForegroundColor Yellow -NoNewline
        $ans = Read-Dt2Input
        if ([string]::IsNullOrWhiteSpace($ans)) { return $false }
        return (Test-YesAnswer $ans)
    }
}

# y/n 답이 "예"인지 판정합니다(Prompt-Confirm 등 공용).
#   ● 한글 입력 상태에서 y 키를 누르면 'ㅛ'(U+315B)가 입력되어 '^[Yy]' 에 맞지 않고 "아니요"로 처리됐습니다(실측).
#     같은 키 자리인 'ㅛ' 도 "예"로 봅니다(n 키 자리의 'ㅜ' 는 원래대로 "아니요"). 파일 인코딩과 무관하도록 코드값으로 씁니다.
function Test-YesAnswer {
    param([string]$Answer)
    if ([string]::IsNullOrWhiteSpace($Answer)) { return $false }
    $a = $Answer.Trim()
    return ($a -match '^[Yy]' -or $a.StartsWith([string][char]0x315B))
}

# 입력값 정리 — bash ui-lib 의 dt2_clean_input 과 같은 규칙
#   제어 문자(Esc 키 신호 포함)·폭 없는 공백(U+200B~200D)·BOM(U+FEFF)을 지우고 앞뒤 공백(전각 포함)을 자릅니다.
#   가운데 공백과 한글 등 정상 문자는 그대로 둡니다. 비밀번호는 Prompt-Password 가 따로 받습니다.
function ConvertTo-Dt2CleanInput {
    param([string]$Text)
    if ($null -eq $Text) { return '' }
    $t = $Text -replace '\x1B\[[0-9;?]*[@-~]', '' -replace '\x1BO[@-~]', '' -replace '[\x00-\x1F\x7F]', '' -replace '[\u200B-\u200D\uFEFF]', ''
    return $t.Trim()
}

# Read-Host + 입력값 정리 (자유 입력은 Read-Host 대신 이 함수를 씁니다)
function Read-Dt2Input {
    param([string]$Prompt = '')
    Clear-Dt2PendingInput
    $raw = if ($Prompt) { Read-Host $Prompt } else { Read-Host }
    return (ConvertTo-Dt2CleanInput $raw)
}

# 기본값 없는 y/n 질문 — y 면 $true, n 이면 $false. Enter 만 누르면 다시 묻습니다(한글 입력 상태의 ㅛ·ㅜ 도 받음).
function Read-Dt2YesNo {
    param([string]$Prompt = '선택 [y/n]')
    while ($true) {
        $a = (Read-Dt2Input $Prompt).ToLower()
        if ($a -match '^(y|yes)$' -or $a -eq [string][char]0x315B) { return $true }
        if ($a -match '^(n|no)$' -or $a -eq [string][char]0x315C) { return $false }
        Write-Warn "y 또는 n 을 입력해 주세요."
    }
}

# 번호 선택 대화형 프롬프트 공용 헬퍼 (Prompt-Confirm 의 숫자형 버전)
# - 기본값 번호는 Green, 나머지 번호와 구분자는 Yellow (Prompt-Confirm [Y/n] 패턴과 동일)
# - 유효하지 않은 번호 입력 시 재입력 요구 (빈 입력은 Default 로 처리)
# - 반환값: 선택된 1-based 인덱스 (int)
#
# 사용법:
#   $idx = Prompt-Choice "👉 버전을 선택하세요" @("Ubuntu (최신 LTS)", "Ubuntu-24.04", "Ubuntu-22.04") 1
#   switch ($idx) {
#       1 { $distroId = "Ubuntu" }
#       2 { $distroId = "Ubuntu-24.04" }
#       3 { $distroId = "Ubuntu-22.04" }
#   }
function Prompt-Choice {
    param(
        [string]  $Message,
        [string[]]$Options,
        [int]     $Default = 1   # 1-based 기본 선택 번호
    )
    if ($env:DT2_NONINTERACTIVE -eq "1") {
        Write-Info "비대화형 모드: $Message → 기본값($Default) 자동 선택"
        return $Default
    }
    $result = 0
    do {
        Write-Host ""
        Write-Host "$Message [" -ForegroundColor Yellow -NoNewline
        for ($i = 0; $i -lt $Options.Count; $i++) {
            $num = $i + 1
            if ($num -eq $Default) {
                Write-Host "$num" -ForegroundColor Green -NoNewline
            } else {
                Write-Host "$num" -ForegroundColor Yellow -NoNewline
            }
            if ($i -lt $Options.Count - 1) {
                Write-Host "/" -ForegroundColor Yellow -NoNewline
            }
        }
        Write-Host "]: " -ForegroundColor Yellow -NoNewline
        $ans = Read-Dt2Input
        $ans = $ans.Trim()
        if ($ans -eq "") { $ans = "$Default" }
        [int]::TryParse($ans, [ref]$result) | Out-Null
    } while ($result -lt 1 -or $result -gt $Options.Count)
    return $result
}

# ==============================================================================
# 한글 키보드(IME) 감지 및 비밀번호 입력 공용 헬퍼
# ==============================================================================
# Windows Win32 IME API (ImmGetDefaultIMEWnd / IMC_GETCONVERSIONMODE) 를 통해
# 현재 포그라운드 콘솔 창의 키보드가 한글 입력 모드인지 실시간으로 검사합니다.
if (-not ([System.Management.Automation.PSTypeName]'DevTools2.ImeHelper').Type) {
    try {
        Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;

namespace DevTools2 {
    public class ImeHelper {
        [DllImport("user32.dll")]
        public static extern IntPtr GetForegroundWindow();

        [DllImport("imm32.dll")]
        public static extern IntPtr ImmGetDefaultIMEWnd(IntPtr hWnd);

        [DllImport("user32.dll")]
        public static extern IntPtr SendMessage(IntPtr hWnd, uint Msg, IntPtr wParam, IntPtr lParam);

        private const uint WM_IME_CONTROL = 0x0283;
        private const uint IMC_GETCONVERSIONMODE = 0x0001;
        private const int IME_CMODE_HANGUL = 0x0001;

        public static bool IsHangulMode() {
            try {
                IntPtr hwnd = GetForegroundWindow();
                if (hwnd == IntPtr.Zero) return false;
                IntPtr imeWnd = ImmGetDefaultIMEWnd(hwnd);
                if (imeWnd == IntPtr.Zero) return false;
                IntPtr mode = SendMessage(imeWnd, WM_IME_CONTROL, (IntPtr)IMC_GETCONVERSIONMODE, IntPtr.Zero);
                return ((mode.ToInt32() & IME_CMODE_HANGUL) != 0);
            } catch {
                return false;
            }
        }
    }
}
'@ -ErrorAction SilentlyContinue
    } catch {}
}

# 현재 활성 창의 키보드가 한글 입력 상태인지 여부 반환 ($true / $false)
function Test-IsHangulIme {
    try {
        if ([System.Management.Automation.PSTypeName]'DevTools2.ImeHelper'.Type) {
            return [DevTools2.ImeHelper]::IsHangulMode()
        }
    } catch {}
    return $false
}

# 비밀번호 입력 대화형 프롬프트 공용 헬퍼 (한글/다국어 IME 상태 감지 + 비영문 문자 입력 시 경고 및 재입력 유도)
# - 입력 전: 키보드가 한글/다국어 모드이면 주황색 경고 메시지 출력
# - 입력 후: 마스킹으로 인해 비영문(한글, 일어, 중문, 전각문자 등)이 들어간 경우 에러 경고 후 재입력
# - 반환값: SecureString
#
# 사용법:
#   $securePw = Prompt-Password "👉 비밀번호(password) 입력: "
function Prompt-Password {
    param(
        [string]$Message = "👉 비밀번호(password) 입력: "
    )
    while ($true) {
        # 1. 입력 직전 실시간 한글 IME 상태 확인 및 경고
        if (Test-IsHangulIme) {
            Write-Host ""
            Write-Host "  ⚠️  [주의] 현재 키보드가 '한글/다국어' 입력 모드입니다! [한/영] 키를 눌러 영문으로 전환해 주세요." -ForegroundColor Yellow
        }

        Write-Host $Message -ForegroundColor Yellow -NoNewline
        Clear-Dt2PendingInput
        $securePw = Read-Host -AsSecureString

        # 평문으로 변환하여 유효성 및 비영문(Non-ASCII) 포함 여부 검증
        $bstr = [System.Runtime.InteropServices.Marshal]::SecureStringToBSTR($securePw)
        $plain = [System.Runtime.InteropServices.Marshal]::PtrToStringAuto($bstr)
        [System.Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr)

        if ([string]::IsNullOrEmpty($plain)) {
            Write-Warn "비밀번호가 입력되지 않았습니다. 다시 입력해 주세요."
            Write-Host ""
            continue
        }

        # 비영문/비ASCII 문자(한글, 일어, 중문, 전각 기호 등: ASCII 32~126 범위를 벗어나는 모든 유니코드) 검사
        if ($plain -match '[^\u0020-\u007E]') {
            Write-Host ""
            Write-Host "  ❌ [오류] 입력된 비밀번호에 '비영문(한글/다국어/전각)' 문자가 포함되어 있습니다." -ForegroundColor Red
            Write-Host "      키보드를 영문 입력 상태로 전환한 뒤 다시 입력해 주세요." -ForegroundColor Yellow
            Write-Host ""
            continue
        }

        return $securePw
    }
}

# 프로세스 종료 시까지 스피너를 표시해 대기 (타임아웃 없음 — 프로세스가 끝날 때까지 무조건 대기)
# 프로젝트 표준 유니코드 점자 회전 기호(Braille spinner) 사용
#   ● 기다리는 모양은 Wait-WithSpinner 와 같습니다(걸린 시간·받은 양, -ProgressFile 을 주면 진행 막대).
#   ● -NoDoneLine: 끝나면 "[완료] …" 줄을 남기지 않고 스피너 줄을 지웁니다(Wait-WithSpinner 설명 참고).
function Wait-ProcessWithSpinner {
    param(
        [System.Diagnostics.Process]$Process,
        [string]$Message,
        [string[]]$ProgressFile,
        [switch]$NoDoneLine
    )
    # Start-Process 가 실패하면(실행 파일 없음 등) $null 이 넘어오는데, 그대로 두면 $null.HasExited 가
    # 항상 비어 있어 아래 루프가 영원히 돕니다(실측) → 바로 돌아갑니다. 호출부는 ExitCode 로 실패를 판정합니다.
    if ($null -eq $Process) {
        Write-Host "`r  [실패] $Message - 프로세스를 시작하지 못했습니다.        " -ForegroundColor Yellow
        return
    }
    # 조건 블록은 Wait-WithSpinner 안에서 실행되므로 이 함수의 $Process 를 묶어 둡니다(GetNewClosure — 이름이 겹쳐도 안전하게)
    $cond = { $Process.HasExited }.GetNewClosure()
    $null = Wait-WithSpinner -Message $Message -Condition $cond -MaxTimeoutSeconds ([int]::MaxValue) -ProgressFile $ProgressFile -NoDoneLine:$NoDoneLine
}

# 조건(scriptblock)이 참이 될 때까지 스피너를 표시해 대기 (타임아웃 지원, 초과 시 $false 반환)
# ⚠️ 호출부는 반드시 반환값을 확인해야 합니다 — 확인하지 않으면 타임아웃 후에도 마치
# 정상 완료된 것처럼 다음 단계로 조용히 넘어갈 수 있습니다(0.setup-wsl.ps1에서 실측 확인:
# PowerShell은 아직 안 끝난 프로세스의 .ExitCode를 읽어도 예외 없이 빈 값만 반환하므로
# "-eq 3010" 등의 비교가 조용히 false가 되어버림).
#
# 진행률 표시 (선택 — 스피너만 돌면 멈춘 것처럼 보이는 긴 작업용):
#   ● 기본: 스피너 옆에 걸린 시간("12초")을 붙입니다(리눅스 run_with_spinner 와 같은 모양).
#   ● -ProgressFile <파일>: 자식 프로세스 출력(리다이렉트한 파일)에서 마지막 "45.0%" 를 읽어
#     Download-WithProgress 와 같은 게이지 막대로 보여 줍니다(예: dism.exe). 숫자가 없으면 스피너만 돕니다.
#   ● -ChildDrawsProgress: 자식이 콘솔에 직접 진행률 막대를 그리는 경우(wsl.exe --install/--update/--import).
#     wsl.exe 는 stderr 가 "진짜 콘솔"일 때만 막대를 그리고(파일·파이프면 아무것도 안 그림 — WSL 소스
#     ConsoleProgressBar.cpp 확인), 지금 커서 위치에 쓴 뒤 커서를 되돌립니다. 그래서 스피너 줄 아래 한 줄을
#     비워 자식에게 주고, 스피너는 그 위 줄에만 다시 씁니다(Write-Dt2ConsoleRow — 커서 저장·복원 VT 문자열 한 번 쓰기).
#     호출부는 자식의 stderr 를 리다이렉트하지 말고(콘솔 상속) stdout 만 파일로 받아야 합니다(줄이 밀리지 않게).
#     콘솔 버퍼를 다룰 수 없는 호스트(ISE·출력 리다이렉트)에서는 막대와 겹치지 않도록 한 줄만 쓰고 조용히 기다립니다.
#
# 끝났을 때 남기는 줄:
#   ● "[완료] <문구> 완료 (N초)" — 문구 끝의 "(진행) 중"은 떼어 씁니다("설치 진행 중" → "설치 완료", "확인 중 (WSL)" → "확인 (WSL) 완료").
#     예전에는 "설치 진행 중 완료!" 처럼 어색하게 이어졌습니다.
#   ● -NoDoneLine: 성공·실패를 호출부가 바로 다음 줄로 따로 알리는 경우(예: winget 설치 → "[성공] … 설치 완료") 완료 줄을
#     남기지 않고 스피너 줄을 지웁니다(같은 내용이 두 줄로 나오지 않게). 제한 시간 초과 줄은 그대로 남깁니다.
function Wait-WithSpinner {
    param(
        [string]$Message,
        [scriptblock]$Condition,
        [int]$MaxTimeoutSeconds = 300,
        [string[]]$ProgressFile,
        [switch]$ChildDrawsProgress,
        [switch]$NoDoneLine
    )
    $spinner = $global:DT2_SPINNER_FRAMES
    $spinIdx = 0
    $startTime = Get-Date
    $_wsPct = $null
    # 받은 양(256KB 이상일 때만 — 다운로드가 없는 단계에 숫자가 붙지 않게, 리눅스 스피너와 같은 기준)
    $_wsNetBase = Get-Dt2NetReceivedBytes
    $_wsNet = ""
    # -ChildDrawsProgress: 스피너를 그릴 줄 번호($_wsRow). 콘솔 버퍼를 못 쓰면 $null → 한 줄만 쓰고 기다림
    $_wsRow = $null
    $_wsQuiet = $false
    if ($ChildDrawsProgress) {
        if (Test-Dt2ConsoleBuffer) {
            Write-Host "  [$($spinner[0])] $Message..." -ForegroundColor Cyan
            $_wsRow = $Host.UI.RawUI.CursorPosition.Y - 1
        } else {
            Write-Host "  [$($spinner[0])] $Message... (진행 상황은 아래에 표시됩니다)" -ForegroundColor Cyan
            $_wsQuiet = $true
        }
    }
    while ($true) {
        $elapsed = (Get-Date) - $startTime
        $_wsSec = [int][math]::Floor($elapsed.TotalSeconds)
        $_wsTime = if ($_wsSec -ge 3) { " (${_wsSec}초)" } else { "" }
        $_wsTimedOut = $elapsed.TotalSeconds -gt $MaxTimeoutSeconds
        $done = $false
        if (-not $_wsTimedOut) { $done = [bool](& $Condition) }
        if ($_wsTimedOut -or $done) {
            if ($_wsTimedOut) {
                $_wsFinal = "  [시간 초과] $Message (제한 시간 초과)"; $_wsColor = 'Red'
            } else {
                $_wsDoneMsg = $Message -replace '\s*(진행\s*)?중(\s*\([^)]*\))?(\.\.\.)?\s*$', '$2'
                $_wsFinal = "  [완료] $_wsDoneMsg 완료$_wsTime"; $_wsColor = 'Green'
                if ($NoDoneLine) { $_wsFinal = "" }
            }
            if ($null -ne $_wsRow) {
                # 자식이 쓰던 아래 줄을 지우고 스피너 줄로 돌아가 결과를 씀 → 커서는 결과 다음 줄 맨 앞
                Write-Dt2ConsoleRow -Row ($_wsRow + 1) -Text "" -Color 'Gray'
                Write-Dt2ConsoleRow -Row $_wsRow -Text "" -Color 'Gray'
                try { $Host.UI.RawUI.CursorPosition = New-Object System.Management.Automation.Host.Coordinates 0, $_wsRow } catch {}
                if ($_wsFinal) { Write-Host ($_wsFinal + (" " * 8)) -ForegroundColor $_wsColor }
            } elseif ($_wsQuiet) {
                if ($_wsFinal) { Write-Host $_wsFinal -ForegroundColor $_wsColor }
            } elseif ($_wsFinal) {
                Write-Host ("`r" + $_wsFinal + (" " * 8)) -ForegroundColor $_wsColor
            } else {
                # 완료 줄 없이 끝냄: 스피너 줄을 공백으로 덮고 줄 맨 앞으로 돌아감(다음 출력이 그 자리에 씀)
                Write-Host -NoNewline ("`r" + (" " * ((Get-Dt2ConsoleWidth) - 1)) + "`r")
            }
            return (-not $_wsTimedOut)
        }

        # 진행률 파일은 0.6초마다만 읽음(매 프레임 파일을 열면 비용이 큼)
        if ($ProgressFile -and ($spinIdx % 4 -eq 0)) {
            $_wsP = Get-Dt2LastPercent -Path $ProgressFile
            if ($null -ne $_wsP) { $_wsPct = $_wsP }
        }
        if ($null -ne $_wsNetBase -and ($spinIdx % 4 -eq 0)) {
            $_wsNow = Get-Dt2NetReceivedBytes
            if ($null -ne $_wsNow -and ($_wsNow - $_wsNetBase) -ge 256KB) { $_wsNet = "받음 " + (Format-Dt2Bytes ($_wsNow - $_wsNetBase)) }
        }

        $char = $spinner[$spinIdx % $spinner.Count]
        $_wsLine = Format-Dt2SpinnerLine -Char $char -Message $Message -TimeText $_wsTime -Percent $_wsPct -NetText $_wsNet
        if ($null -ne $_wsRow) {
            # 자식이 무언가 출력해 커서가 예약한 줄(row+1)을 벗어나면, 지금 자리에 스피너 줄을 새로 잡음
            $_wsCurY = $null
            try { $_wsCurY = $Host.UI.RawUI.CursorPosition.Y } catch {}
            if ($null -ne $_wsCurY -and $_wsCurY -ne ($_wsRow + 1)) {
                Write-Host ""
                $_wsRow = $Host.UI.RawUI.CursorPosition.Y - 1
            }
            Write-Dt2ConsoleRow -Row $_wsRow -Text $_wsLine -Color 'Cyan'
        } elseif (-not $_wsQuiet) {
            Write-Host -NoNewline ("`r" + $_wsLine + "       ") -ForegroundColor Cyan
        }
        Start-Sleep -Milliseconds 150
        $spinIdx++
    }
}

# 문자열이 콘솔에서 차지하는 칸 수(한글·한자·전각·이모지는 2칸) — 줄이 창 폭을 넘어 접히지 않게 맞출 때 씀
function Get-Dt2DisplayWidth {
    param([string]$Text)
    if ([string]::IsNullOrEmpty($Text)) { return 0 }
    $w = 0
    foreach ($ch in $Text.ToCharArray()) {
        $c = [int]$ch
        if ($c -ge 0xDC00 -and $c -le 0xDFFF) { continue }          # 서로게이트 뒤쪽(앞쪽에서 2칸으로 셈)
        if (($c -ge 0x1100 -and $c -le 0x115F) -or ($c -ge 0x2E80 -and $c -le 0xA4CF) -or
            ($c -ge 0xAC00 -and $c -le 0xD7A3) -or ($c -ge 0xF900 -and $c -le 0xFAFF) -or
            ($c -ge 0xFE30 -and $c -le 0xFE4F) -or ($c -ge 0xFF00 -and $c -le 0xFF60) -or
            ($c -ge 0xFFE0 -and $c -le 0xFFE6) -or ($c -ge 0xD800 -and $c -le 0xDBFF)) {
            $w += 2
        } else {
            $w += 1
        }
    }
    return $w
}

# 콘솔 창 폭(모르면 80)
function Get-Dt2ConsoleWidth {
    try {
        $w = $Host.UI.RawUI.WindowSize.Width
        if ($w -gt 0) { return [int]$w }
    } catch {}
    return 80
}

# 게이지 막대 문자열 "[=====  45.0%  ]" (가운데에 퍼센트) — Download-WithProgress·Wait-WithSpinner 공용
function Format-Dt2ProgressBar {
    param([double]$Percent, [int]$Width = 50)
    if ($Percent -lt 0) { $Percent = 0 }
    if ($Percent -gt 100) { $Percent = 100 }
    $filled = [int][math]::Floor($Width * ($Percent / 100))
    $pctStr = (" {0:N1}% " -f $Percent)
    $leftLen = [int](($Width - $pctStr.Length) / 2)
    $barChars = New-Object char[] $Width
    for ($k = 0; $k -lt $Width; $k++) {
        if ($k -ge $leftLen -and $k -lt ($leftLen + $pctStr.Length)) {
            $barChars[$k] = $pctStr[$k - $leftLen]
        } elseif ($k -lt $filled) {
            $barChars[$k] = '='
        } else {
            $barChars[$k] = ' '
        }
    }
    return "[" + (-join $barChars) + "]"
}

# 스피너 한 줄: "  [⠋] 메시지... [====  45.0%  ] (12초)" — 창 폭을 넘지 않게 막대 폭을 줄이거나 뺌
#   (줄이 접히면 `r 로 되돌아갈 자리가 어긋나 줄이 계속 쌓임 — 리눅스 _common.sh _dt2_fit 과 같은 이유)
function Format-Dt2SpinnerLine {
    param([string]$Char, [string]$Message, [string]$TimeText = "", $Percent = $null, [string]$NetText = "")
    $head = "  [$Char] $Message..."
    $room = (Get-Dt2ConsoleWidth) - 1 - 8 - (Get-Dt2DisplayWidth ($head + $TimeText))   # 8 = 뒤에 덧쓰는 공백 여유
    if ($room -lt 0) { return $head }
    $mid = ""
    if ($null -ne $Percent) {
        $barWidth = [math]::Min(40, $room - 3)            # " [" + "]"
        $pctText = (" {0:N1}%" -f [double]$Percent)
        if ($barWidth -ge 14) {
            $mid = " $(Format-Dt2ProgressBar -Percent $Percent -Width $barWidth)"
        } elseif ($room -ge $pctText.Length) {
            $mid = $pctText
        }
        $room -= (Get-Dt2DisplayWidth $mid)
    }
    # 받은 양은 막대·시간 다음 순서 — 남은 칸에 들어갈 때만 붙임(줄이 접히지 않게)
    $net = ""
    if ($NetText -and $room -ge (Get-Dt2DisplayWidth (", " + $NetText))) { $net = ", $NetText" }
    if ($TimeText -and $net) {
        # " (12초)" 안에 넣어 " (12초, 받음 30.1MB)" 로 — 구분자는 ASCII(· 는 한국어 콘솔에서 2칸이라 폭 계산이 어긋남)
        $timeOpen = $TimeText.TrimEnd([char]41)   # 41 = ')' — 문자열 안 하위 식에 ')' 를 쓰면 PS 파서가 닫는 괄호로 봄
        return ($head + $mid + $timeOpen + $net + ")")
    }
    if ($net) { return "$head$mid ($NetText)" }
    return "$head$mid$TimeText"
}

# 이 PC 가 지금까지 받은 바이트 합(켜진 네트워크 어댑터, 루프백·Hyper-V 가상 어댑터 제외 — WSL 트래픽이 두 번 세지지 않게)
#   리눅스 _common.sh 의 dt2_net_meter(/proc/net/dev)와 같은 방식 — 다운로드를 직접 하지 않는 명령(winget·wsl.exe)의 받은 양을 보여 줄 때 씀.
#   알 수 없으면 $null
function Get-Dt2NetReceivedBytes {
    try {
        $sum = [int64]0
        foreach ($n in [System.Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces()) {
            if ($n.OperationalStatus -ne 'Up') { continue }
            if ($n.NetworkInterfaceType -eq 'Loopback') { continue }
            if ($n.Name -match 'vEthernet' -or $n.Description -match 'Hyper-V') { continue }
            $sum += $n.GetIPStatistics().BytesReceived
        }
        return $sum
    } catch {
        return $null
    }
}

# 바이트 → "512KB" · "42.1MB" · "1.2GB" (리눅스 _dt2_hbytes 와 같은 모양)
function Format-Dt2Bytes {
    param([double]$Bytes)
    if ($Bytes -ge 1GB) { return ("{0:N1}GB" -f ($Bytes / 1GB)) }
    if ($Bytes -ge 1MB) { return ("{0:N1}MB" -f ($Bytes / 1MB)) }
    return ("{0}KB" -f [int]($Bytes / 1KB))
}

# 파일(들)의 끝부분에서 마지막 "45.0%" 숫자를 찾음(없으면 $null)
#   ● 자식이 쓰는 중인 파일이라 공유 모드로 열고, 끝 8KB 만 읽음.
#   ● UTF-16LE(wsl.exe 등)·OEM 코드 페이지(dism.exe) 모두 숫자와 % 는 같은 바이트라, NUL 을 지운 뒤 ASCII 로 봄.
#   ● 소수점이 쉼표인 로캘("45,0%")도 받음.
function Get-Dt2LastPercent {
    param([string[]]$Path)
    $best = $null
    foreach ($p in $Path) {
        if (-not $p -or -not (Test-Path -LiteralPath $p)) { continue }
        $fs = $null
        try {
            $fs = New-Object System.IO.FileStream($p, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]'ReadWrite, Delete')
            $len = $fs.Length
            if ($len -le 0) { continue }
            $take = [int][math]::Min(8192, $len)
            [void]$fs.Seek($len - $take, [System.IO.SeekOrigin]::Begin)
            $buf = New-Object byte[] $take
            $n = $fs.Read($buf, 0, $take)
            $text = [System.Text.Encoding]::ASCII.GetString($buf, 0, $n) -replace "`0", ""
            $ms = [regex]::Matches($text, '(\d{1,3})(?:[.,](\d))?\s?%')
            if ($ms.Count -gt 0) {
                $m = $ms[$ms.Count - 1]
                $v = [double]$m.Groups[1].Value
                if ($m.Groups[2].Success) { $v += [double]$m.Groups[2].Value / 10 }
                if ($v -le 100) { $best = $v }
            }
        } catch {
        } finally {
            if ($fs) { $fs.Dispose() }
        }
    }
    return $best
}

# 스피너 줄을 위 줄에 다시 쓸 수 있는지(커서 위치 읽기 + VT 제어 문자 처리) — ISE·출력 리다이렉트·VT 미지원이면 $false
function Test-Dt2ConsoleBuffer {
    try {
        if ([Console]::IsOutputRedirected) { return $false }
        if (-not $Host.UI.SupportsVirtualTerminal) { return $false }
        $null = $Host.UI.RawUI.CursorPosition
        $null = $Host.UI.RawUI.BufferSize
        return $true
    } catch {
        return $false
    }
}

# 콘솔의 <Row> 줄(지금 커서보다 위)을 다시 쓰고 커서는 제자리로 — 남는 칸은 지움
#   -ChildDrawsProgress 에서 자식(wsl.exe)이 커서 위치에 막대를 그리는 동안 스피너 줄만 갱신할 때 씀
#   ● VT 문자열 하나(커서 저장 ESC 7 → n 줄 위로 → 줄 맨 앞 → 글자 → 줄 끝까지 지움 → 커서 복원 ESC 8)를 한 번에 씁니다.
#     콘솔은 쓰기 한 번을 통째로 처리하므로, 그 사이 자식이 엉뚱한 줄에 막대를 그리지 않습니다.
#   ● 예전에는 SetBufferContents 로 칸(셀)마다 직접 써서, 한글 같은 2칸 글자의 앞·뒤 칸 처리가 호스트·터미널에 따라
#     어긋나면 글자가 겹쳐 보였습니다(WSL 설치 중 보고됨). 일반 글자 출력이라 폭은 터미널이 스스로 맞춥니다.
function Write-Dt2ConsoleRow {
    param([int]$Row, [string]$Text, [string]$Color = 'Gray')
    try {
        $up = [int]$Host.UI.RawUI.CursorPosition.Y - $Row
        if ($Row -lt 0 -or $up -lt 0) { return }
        $e = [char]27
        # Write-Host -ForegroundColor 의 Cyan·Green 등은 밝은 색이라 같은 밝은 색 코드(9x)로 맞춤
        $sgr = switch ($Color) { 'Cyan' { '96' } 'Green' { '92' } 'Red' { '91' } 'Yellow' { '93' } default { '0' } }
        $move = if ($up -gt 0) { "$e[${up}A" } else { "" }
        # $Host.UI.Write: 유니코드 그대로 씀([Console]::Write 는 PS 5.1 에서 CP949 로 바꿔 점자 스피너가 '?' 로 깨짐 — 실측)
        $Host.UI.Write("${e}7$move`r$e[${sgr}m$Text$e[0m$e[K${e}8")
    } catch {}
}

# 시간이 걸리는 작업(scriptblock)을 같은 프로세스의 별도 실행 공간(runspace)에서 돌리고, 끝날 때까지 스피너 표시
# - 예: WSL 을 깨우는 wsl.exe 호출, \\wsl$ 경로 확인·복사처럼 화면에 아무것도 안 나오고 몇 초씩 멈춘 것처럼 보이는 작업
# - Start-Job 은 새 PowerShell 프로세스를 띄워 1~2초가 더 걸리므로 runspace 를 씁니다(PS 5.1 / PS 7 공통).
# - scriptblock 안에서는 이 파일의 함수(Write-Info 등)를 쓸 수 없으니 필요한 값은 -ArgumentList 로 넘기세요.
# - scriptblock 의 오류는 호출부로 전달되지 않으므로, 성공 여부는 반환값이나 결과물(파일 존재 등)로 확인하세요.
# 반환: scriptblock 출력 (시간 초과 시 작업을 멈추고 $null)
function Invoke-WithSpinner {
    param(
        [string]$Message,
        [scriptblock]$ScriptBlock,
        [object[]]$ArgumentList = @(),
        [int]$MaxTimeoutSeconds = 600,
        # 완료 줄을 남기지 않음(Wait-WithSpinner -NoDoneLine) — 호출부가 결과를 따로 알리거나, 알릴 필요가 없는 내부 확인일 때
        [switch]$NoDoneLine
    )
    $ps = [powershell]::Create()
    [void]$ps.AddScript($ScriptBlock.ToString())
    foreach ($arg in $ArgumentList) { [void]$ps.AddArgument($arg) }
    $handle = $ps.BeginInvoke()
    $cond = { $handle.IsCompleted }.GetNewClosure()
    $null = Wait-WithSpinner -Message $Message -Condition $cond -MaxTimeoutSeconds $MaxTimeoutSeconds -NoDoneLine:$NoDoneLine
    $result = $null
    try {
        if ($handle.IsCompleted) {
            $result = $ps.EndInvoke($handle)
        } else {
            $ps.Stop()
        }
    } catch {
        Write-Warn "$Message 중 오류: $($_.Exception.Message)"
    }
    $ps.Dispose()
    return $result
}

# 이 PC 가 ARM64 Windows 인지 — 지금 PowerShell 의 종류가 아니라 PC 의 CPU 를 봅니다.
#   [RuntimeInformation]::OSArchitecture 는 쓰지 않습니다: PowerShell 7.2 이하와 Windows 11 22H2 전의 Windows PowerShell 은 ARM PC 에서도
#   X64 라고 답할 수 있어(.NET 7 에서 고쳐짐), install.ps1 이 x86-64 용 Ubuntu 를 받아 배포판이 켜지지 않게 됩니다.
# 사용법: if (Test-Dt2Arm64Windows) { … }   (오프라인 가져오기는 공용 파일을 불러오지 않아 같은 방법의 Get-PcArch 를 따로 둠)
function Test-Dt2Arm64Windows {
    # PROCESSOR_IDENTIFIER 는 x64 프로그램을 흉내 내어 도는 중에도 실제 CPU("ARMv8 (64-bit) Family …") — vcpkg 와 같은 방법
    if ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64' -or $env:PROCESSOR_ARCHITEW6432 -eq 'ARM64' -or "$env:PROCESSOR_IDENTIFIER" -match '^ARMv\d+ \(64-bit\)') { return $true }
    # 12 = ARM64 (숫자라 Windows 표시 언어와 무관하고, WMI 서비스가 답하므로 이 PowerShell 의 종류와도 무관)
    try { return ([int]@(Get-CimInstance -ClassName Win32_Processor -Property Architecture -ErrorAction Stop)[0].Architecture -eq 12) } catch { return $false }
}

# ==============================================================================
# WSL 디스트로 상태 확인 / 안전 종료 대기 공용 헬퍼
# ==============================================================================
# wsl -l -v 출력에서 null 바이트를 제거한 뒤 파싱하는 방식으로 구현한다.
# (wsl.exe는 UTF-16LE로 출력하므로 PowerShell이 null 바이트를 포함하는 경우가 있음)

# WSL 배포판 이름 목록 — 등록된 것 모두, -Running 이면 실행 중인 것만. 조회에 실패하면(또는 없으면) 빈 목록.
#   ● wsl.exe 의 목록 출력은 UTF-16 이라 글자 사이에 NUL 이 섞여 오므로 지웁니다(WSL_UTF8=1 이면 섞이지 않음 — 둘 다 처리).
#   ● 받을 때는 @(…) 로 감싸십시오: 이름이 하나뿐이면 PowerShell 이 문자열로 풀어, [0] 이 첫 글자가 됩니다.
# 사용법: $names = @(Get-Dt2WslDistroNames)
function Get-Dt2WslDistroNames {
    param([switch]$Running)
    $raw = if ($Running) { wsl.exe --list --running --quiet 2>$null } else { wsl.exe --list --quiet 2>$null }
    if ($LASTEXITCODE -ne 0) { return }
    $raw -split "`r?`n" | ForEach-Object { ($_ -replace "`0", "").Trim() } | Where-Object { $_ }
}

# 지정한 WSL 디스트로가 현재 Running 상태인지 여부를 반환한다.
# 사용법: $isRunning = Test-WslDistroRunning "devtools2"
function Test-WslDistroRunning {
    param([string]$Distro)
    # 실행 중인 배포판 이름만 받아(--running --quiet) 이름 전체가 같은지 봅니다.
    #   예전에는 wsl -l -v 의 상태 글자 "Running" 을 찾았는데, 상태 글자는 Windows 언어에 따라 바뀔 수 있어
    #   그때는 실행 중이어도 늘 거짓이 됐습니다. 이름만 비교하면 언어와 무관합니다.
    # 배포판 이름은 줄 전체로 정확히 비교합니다("devtools2" 가 "devtools2-old" 에 매치되지 않도록).
    return (@(Get-Dt2WslDistroNames -Running) -contains $Distro)
}

# wsl --shutdown 을 실행한 뒤 지정한 디스트로가 완전히 Stopped 될 때까지 스피너로 대기한다.
# - 타임아웃(기본 60초) 초과 시 오류 메시지 출력 후 $false 반환
# - 성공 시 $true 반환
#
# 사용법:
#   if (-not (Invoke-WslShutdown -Distro "devtools2")) {
#       Write-Fail "WSL 종료 실패"
#       Pause-Script; exit 1
#   }
function Invoke-WslShutdown {
    param(
        [string]$Distro          = "devtools2",
        [int]   $TimeoutSeconds  = 60,
        [string]$ShutdownMessage = "WSL 가상 머신 완전 종료 대기 중"
    )

    Write-Info "wsl --shutdown 실행 중..."
    wsl --shutdown 2>$null
    # 종료 명령 자체가 실패하면(WSL 서비스 오류 등) 아래 대기는 시간 초과로만 끝나 원인을 알 수 없으므로 종료 코드를 함께 알립니다.
    $shutdownExit = $LASTEXITCODE
    if ($shutdownExit -ne 0) {
        Write-Warn "wsl --shutdown 이 실패했습니다(종료 코드: $shutdownExit). 배포판이 멈췄는지 계속 확인합니다."
    }

    # 디스트로가 이미 Stopped 상태이면 즉시 성공 반환
    if (-not (Test-WslDistroRunning -Distro $Distro)) {
        Write-Host "  [완료] $Distro 이미 종료됨 — 즉시 계속합니다." -ForegroundColor Green
        return $true
    }

    $spinner   = $global:DT2_SPINNER_FRAMES
    $spinIdx   = 0
    $startTime = Get-Date

    while ($true) {
        $elapsed = (Get-Date) - $startTime

        # 타임아웃 초과 시 실패
        if ($elapsed.TotalSeconds -gt $TimeoutSeconds) {
            Write-Host ""
            Write-Fail "WSL 종료 대기 시간 초과 (${TimeoutSeconds}초 초과)"
            Write-Info "  → PC를 재부팅한 후 다시 실행해 주세요."
            return $false
        }

        # 디스트로가 멈췄으면 성공
        if (-not (Test-WslDistroRunning -Distro $Distro)) {
            $sec = [int]$elapsed.TotalSeconds
            # 문구 끝 "(진행) 중"은 떼어 씀(Wait-WithSpinner 와 같은 규칙 — "대기 중 완료" 대신 "대기 완료")
            $_doneMsg = $ShutdownMessage -replace '\s*(진행\s*)?중(\s*\([^)]*\))?(\.\.\.)?\s*$', '$2'
            Write-Host "`r  [완료] $_doneMsg 완료 (${sec}초 소요)   " -ForegroundColor Green
            return $true
        }

        $remaining = [int]($TimeoutSeconds - $elapsed.TotalSeconds)
        $char      = $spinner[$spinIdx % $spinner.Count]
        Write-Host -NoNewline "`r  [$char] $ShutdownMessage... (제한 ${TimeoutSeconds}초 / 남은 ${remaining}초)   " -ForegroundColor Cyan
        Start-Sleep -Milliseconds 500
        $spinIdx++
    }
}

# ==============================================================================
# 다운로드 게이지 프로그레스 바 공용 헬퍼 (스트림 기반 실시간 프로그레스 바)
# ==============================================================================
# Bash 환경(_common.sh 의 download_with_progress)과 100% 동일한 게이지 바로 렌더링합니다.
# 사용법:
#   # 단일 URL:
#   $ok = Download-WithProgress -Url "https://example.com/file.zip" -DestinationPath "$env:TEMP\file.zip" -Description "AutoHotkey v2"
#   # 다중 URL 폴백:
#   $ok = Download-WithProgress -Urls @("http://mirror1/f.zip", "http://mirror2/f.zip") -DestinationPath "$env:TEMP\file.zip"
function Download-WithProgress {
    param(
        [string]  $Url,
        [string[]]$Urls,
        [string]  $DestinationPath,
        [string]  $Description = "파일"
    )

    $targetUrls = @()
    if ($Urls -and $Urls.Count -gt 0) {
        $targetUrls = $Urls
    } elseif ($Url) {
        $targetUrls = @($Url)
    }

    if ($targetUrls.Count -eq 0) {
        return $false
    }

    $destDir = Split-Path $DestinationPath -Parent
    if (-not [string]::IsNullOrEmpty($destDir) -and -not (Test-Path $destDir)) {
        New-Item -ItemType Directory -Path $destDir -Force | Out-Null
    }

    $finalSuccess = $false
    $attempt = 1

    for ($i = 0; $i -lt $targetUrls.Count; $i++) {
        $currentUrl = $targetUrls[$i]
        $domain = $currentUrl
        try {
            $domain = ([System.Uri]$currentUrl).Host
        } catch {}

        if ($targetUrls.Count -gt 1) {
            Write-Host "   📥 $Description 다운로드 시도 [$($i + 1)/$($targetUrls.Count)] ($domain)..." -ForegroundColor Cyan
        } else {
            Write-Host "   📥 $Description 다운로드 중..." -ForegroundColor Cyan
        }

        Remove-Item $DestinationPath -Force -ErrorAction SilentlyContinue

        $downloadSuccess = $false
        $failReason = ""
        $downloadedBytes = 0
        $diskFull = $false
        $getResp = $null
        $inStream = $null
        $outStream = $null

        try {
            $getReq = [System.Net.HttpWebRequest]::Create($currentUrl)
            $getReq.Timeout = 10000
            $getReq.ReadWriteTimeout = 60000
            $getReq.AllowAutoRedirect = $true
            $getReq.Headers.Add('Cache-Control', 'no-cache, no-store, must-revalidate')
            $getReq.Headers.Add('Pragma', 'no-cache')

            $getResp = $getReq.GetResponse()
            $totalBytes = $getResp.ContentLength
            $inStream = $getResp.GetResponseStream()

            $outStream = [System.IO.File]::Create($DestinationPath)
            $buffer = New-Object byte[] 65536
            $barLen = 50
            $lastUpdate = [DateTime]::MinValue

            while (($bytesRead = $inStream.Read($buffer, 0, $buffer.Length)) -gt 0) {
                $outStream.Write($buffer, 0, $bytesRead)
                $downloadedBytes += $bytesRead

                $now = [DateTime]::UtcNow
                if (($now - $lastUpdate).TotalMilliseconds -ge 80 -or ($totalBytes -gt 0 -and $downloadedBytes -eq $totalBytes)) {
                    $lastUpdate = $now
                    if ($totalBytes -gt 0) {
                        $pct = ($downloadedBytes / $totalBytes) * 100
                        # 막대 모양은 Wait-WithSpinner -ProgressFile 과 같은 함수로 그림(Format-Dt2ProgressBar)
                        $bar = Format-Dt2ProgressBar -Percent $pct -Width $barLen
                        Write-Host -NoNewline "`r   $bar"
                    } else {
                        $mb = [math]::Round($downloadedBytes / 1MB, 1)
                        Write-Host -NoNewline "`r   [ 다운로드 중... ${mb} MB ]"
                    }
                }
            }

            # 다운로드 완료 후 게이지 바 라인 지우기
            Write-Host -NoNewline ("`r   " + (" " * ($barLen + 4)) + "`r")
            # 연결이 중간에 끊겨도 Read() 가 0 을 돌려주면 루프가 정상 종료되므로,
            # 서버가 알려준 크기(Content-Length)보다 적게 받았으면 실패로 처리합니다.
            if ($totalBytes -gt 0 -and $downloadedBytes -ne $totalBytes) {
                throw "다운로드가 중간에 끊겼습니다 ($downloadedBytes / $totalBytes bytes)"
            }
            $downloadSuccess = $true
        } catch {
            $downloadSuccess = $false
            # .NET 호출 예외는 바깥 문구("…호출하는 동안 예외가 발생했습니다")보다 안쪽 예외에 실제 이유(이름 풀이 실패·404·프록시 등)가 있음
            $failReason = $_.Exception.GetBaseException().Message
            $diskFull = $_.Exception.GetBaseException().HResult -eq -2147024784   # 0x80070070 — 다시 받아도 같음
        } finally {
            if ($outStream) { try { $outStream.Close() } catch {} }
            if ($inStream) { try { $inStream.Close() } catch {} }
            if ($getResp) { try { $getResp.Close() } catch {} }
        }

        if ($downloadSuccess -and (Test-Path $DestinationPath) -and (Get-Item $DestinationPath).Length -gt 0) {
            $finalSuccess = $true
            break
        } elseif ($downloadedBytes -gt 0 -and -not $diskFull -and $attempt -lt 4) {
            # 받던 중에 끊기면 같은 주소에서 다시 받습니다(bash 의 download_with_progress 와 같음) — 한 번 끊겼다고 그 도구가 빠지지 않게
            $attempt++; $i--
            Write-Warn "   → 받던 중에 끊겨 다시 받습니다 ($attempt/4): $failReason"
            Start-Sleep -Seconds 2
        } else {
            $attempt = 1
            # 이유를 함께 알립니다 — 예전에는 버려서, 막힌 것이 프록시인지 이름 풀이인지 주소(404)인지 알 수 없었습니다.
            if ([string]::IsNullOrWhiteSpace($failReason)) { $failReason = "받은 파일이 비어 있음" }
            if ($targetUrls.Count -gt 1) {
                $nextMsg = if ($i -lt $targetUrls.Count - 1) { " 다음 미러로 전환합니다..." } else { "" }
                Write-Warn "   → 미러 [$($i + 1)] ($domain) 다운로드 실패: $failReason.$nextMsg"
            } else {
                Write-Warn "   → $Description 다운로드 실패 ($domain): $failReason"
            }
            Remove-Item $DestinationPath -Force -ErrorAction SilentlyContinue
        }
    }

    return $finalSuccess
}

# ==============================================================================
# 콘솔 빠른 편집(QuickEdit) 모드 세션 한정 안전 제어 헬퍼
# ==============================================================================
# Windows 터미널에서 마우스 클릭 시 콘솔 출력이 일시 중단(프리징)되는 현상을 방지합니다.
# - Windows 전체/레지스트리 설정을 건드리지 않고 '현재 PowerShell 세션 핸들'에만 메모리 상에서 적용
# - 자동 복원은 Ctrl+C 중단(Console.CancelKeyPress)뿐입니다. 콘솔 창의 설정이라 스크립트가 끝나도 남으므로, 끄고 나면
#   정상 종료·return·exit 모든 길에서 Restore-ConsoleQuickEdit 를 불러야 합니다(안 부르면 그 창에서 마우스로 글자를 고를 수 없음).
# ==============================================================================
if (-not ([System.Management.Automation.PSTypeName]'DevTools2.ConsoleHelper').Type) {
    try {
        Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;

namespace DevTools2 {
    public static class ConsoleHelper {
        private const int STD_INPUT_HANDLE = -10;
        private const uint ENABLE_QUICK_EDIT_MODE = 0x0040;
        private const uint ENABLE_EXTENDED_FLAGS = 0x0080;

        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern IntPtr GetStdHandle(int nStdHandle);

        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern bool GetConsoleMode(IntPtr hConsoleHandle, out uint lpMode);

        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern bool SetConsoleMode(IntPtr hConsoleHandle, uint dwMode);

        private static uint originalMode = 0;
        private static bool isModified = false;
        private static ConsoleCancelEventHandler cancelHandler = null;
        // 중첩 호출 수: 마스터가 끈 상태에서 하위 스크립트가 다시 Disable/Restore 해도, 하위의 Restore 가
        // "이미 꺼진 모드" 로 originalMode 를 덮어써 복원하는 바람에 마스터 끝의 Restore 가 아무 일도 안 하던 문제 방지.
        // 처음 Disable 때의 모드만 기억하고, 마지막 Restore 에서만 되돌린다.
        private static int depth = 0;

        public static bool DisableQuickEdit() {
            try {
                if (isModified) { depth++; return true; }

                IntPtr hStdin = GetStdHandle(STD_INPUT_HANDLE);
                if (hStdin == IntPtr.Zero || hStdin == (IntPtr)(-1)) return false;

                if (!GetConsoleMode(hStdin, out originalMode)) return false;

                // 이미 수정된 상태라면 중복 등록 방지
                if (!isModified) {
                    // Ctrl+C 이벤트 발생 시 안전 복원 핸들러 등록
                    cancelHandler = new ConsoleCancelEventHandler((sender, args) => {
                        depth = 1;   // Ctrl+C 는 중첩과 상관없이 바로 되돌린다
                        RestoreQuickEdit();
                    });
                    Console.CancelKeyPress += cancelHandler;
                }

                uint newMode = (originalMode & ~ENABLE_QUICK_EDIT_MODE) | ENABLE_EXTENDED_FLAGS;
                bool result = SetConsoleMode(hStdin, newMode);
                if (result) { isModified = true; depth = 1; }
                return result;
            } catch {
                return false;
            }
        }

        public static bool RestoreQuickEdit() {
            try {
                if (!isModified) return true;
                if (depth > 1) { depth--; return true; }   // 바깥 호출이 아직 끈 상태를 쓰는 중

                IntPtr hStdin = GetStdHandle(STD_INPUT_HANDLE);
                if (hStdin == IntPtr.Zero || hStdin == (IntPtr)(-1)) return false;

                bool result = SetConsoleMode(hStdin, originalMode | ENABLE_EXTENDED_FLAGS);
                if (result) {
                    isModified = false;
                    depth = 0;
                    if (cancelHandler != null) {
                        try { Console.CancelKeyPress -= cancelHandler; } catch {}
                        cancelHandler = null;
                    }
                }
                return result;
            } catch {
                return false;
            }
        }
    }
}
'@ -ErrorAction SilentlyContinue
    } catch {}
}

function Disable-ConsoleQuickEdit {
    try {
        if ([System.Management.Automation.PSTypeName]'DevTools2.ConsoleHelper'.Type) {
            return [DevTools2.ConsoleHelper]::DisableQuickEdit()
        }
    } catch {}
    return $false
}

function Restore-ConsoleQuickEdit {
    try {
        if ([System.Management.Automation.PSTypeName]'DevTools2.ConsoleHelper'.Type) {
            return [DevTools2.ConsoleHelper]::RestoreQuickEdit()
        }
    } catch {}
    return $false
}

# ==============================================================================
# 승격 계정 확인 헬퍼 (UAC 에 다른 관리자 계정을 입력한 경우)
# ==============================================================================
# 표준 사용자 계정에서 UAC 창에 다른 관리자 계정의 자격 증명을 넣으면, 승격된 창은 그 관리자 계정으로 돌아
# %USERPROFILE%·HKCU·WSL 배포판 등록·작업 스케줄러 UserId 가 모두 관리자 계정 기준이 됩니다.
# 승격 창은 같은 로그온 세션에서 뜨므로, 같은 세션의 탐색기(explorer.exe) 소유자 = 실제로 쓰는 사용자로 보고 비교합니다.
#   ● 인자로 원래 사용자를 넘기지 않아도 되어 irm | iex·-File·마스터 경유 실행 모두 같은 방식으로 확인합니다.
#   ● 판단할 수 없으면(탐색기 없음·여러 소유자·조회 실패) 막지 않습니다.
#   ● 한 프로세스에서 한 번만 확인합니다(마스터가 확인했으면 하위 스크립트는 다시 묻지 않음).
# 반환: 계속 진행하면 $true, 중단해야 하면 $false
function Confirm-ElevatedUserMatchesDesktop {
    if ($env:DT2_ELEVATED_USER_OK -eq '1') { return $true }
    $owners = @()
    $me = ""
    try {
        $me = [Security.Principal.WindowsIdentity]::GetCurrent().Name
        $sessionId = (Get-Process -Id $PID -ErrorAction Stop).SessionId
        $owners = @(Get-CimInstance Win32_Process -Filter "Name='explorer.exe'" -ErrorAction Stop |
            Where-Object { $_.SessionId -eq $sessionId } |
            ForEach-Object {
                $o = Invoke-CimMethod -InputObject $_ -MethodName GetOwner -ErrorAction SilentlyContinue
                if ($o -and $o.ReturnValue -eq 0 -and -not [string]::IsNullOrWhiteSpace($o.User)) { "$($o.Domain)\$($o.User)" }
            } | Select-Object -Unique)
    } catch {
        return $true
    }
    if ($owners.Count -ne 1 -or [string]::IsNullOrWhiteSpace($me) -or ($owners[0] -ieq $me)) {
        $env:DT2_ELEVATED_USER_OK = '1'
        return $true
    }
    Write-Warn "관리자 권한 창이 지금 로그인한 사용자($($owners[0]))가 아니라 다른 계정($me)으로 실행되었습니다."
    Write-Warn "  UAC 창에 다른 관리자 계정을 입력한 경우로 보입니다. 이대로 진행하면 사용자 폴더·HKCU 설정·WSL 배포판·"
    Write-Warn "  로그온 작업이 모두 '$me' 계정에 만들어져, 로그인한 사용자는 쓸 수 없습니다."
    Write-Warn "  DevTools2 를 쓸 사용자 계정에 관리자 권한을 준 뒤 그 계정으로 다시 실행하는 것을 권장합니다."
    if (Prompt-Confirm "그래도 '$me' 계정 기준으로 계속 진행하시겠습니까?" "N") {
        $env:DT2_ELEVATED_USER_OK = '1'
        return $true
    }
    return $false
}

# ==============================================================================
# 관리자 권한 승격 재실행 헬퍼 (비관리자 창에서 단독 실행했을 때)
# ==============================================================================
# 마스터 스크립트를 거치면 이미 관리자라 쓰이지 않고, 하위 스크립트를 단독 실행했을 때만 쓰입니다.
#   ● _devtools2 는 비공개 저장소라 원격(raw)에서 다시 받을 수 없으므로, 같은 저장소의 로컬 파일을 다시 실행합니다.
#     파일은 UTF-8 로 읽어 메모리에서 실행합니다(PS 5.1 이 NoBOM 한글 파일을 CP949 로 읽어 파싱이 깨지는 문제 회피).
#   ● 공개 저장소의 install.ps1 처럼 원격 주소로 다시 실행할 때는 -OnlineUrl 을 줍니다.
#   ● 끝나거나 오류로 멈춘 뒤에도 결과를 읽을 수 있도록 마지막에 엔터를 기다립니다(예전에는 끝나자마자 창이 닫혔습니다).
#     스크립트 안의 exit 로 끝나도 finally 가 실행됩니다(PS 5.1 실측).
#   ● 명령은 작은따옴표만 쓰는 한 줄로 만들어 -Command 로 넘깁니다(큰따옴표가 없어 명령줄 따옴표 처리와 겹치지 않음).
#     Base64 로 인코딩한 명령 전달 방식은 백신 오탐(Trojan:Win32/Commando.A!ml)을 일으켜 쓰지 않습니다(테스트 5-11).
# 사용법:
#   Start-ElevatedRelaunch -RepoScriptPath 'scripts/windows/dev-env/tool.setup-zed.ps1' -Parameters ([ordered]@{ WslDistro = $WslDistro })
#   RepoScriptPath 는 _devtools2 저장소 안의 경로(Get-Dt2RepoRoot 기준). -ScriptFilePath 로 파일을 직접 줄 수도 있습니다.
#   Parameters 값: 빈 문자열·$false 는 생략, $true(스위치)는 "-이름" 만, 그 밖은 "-이름 '값'".

# _devtools2 저장소의 Windows 경로(\\wsl.localhost\<배포판>\var\opt\_devtools2 등)
#   DT2_REPO_WIN(이번 설치가 정한 값) → DEVTOOLS2(사용자 환경 변수) → 기본 배포판 devtools2 순서로 찾습니다.
function Get-Dt2RepoRoot {
    foreach ($cand in @($env:DT2_REPO_WIN, $env:DEVTOOLS2)) {
        if (-not [string]::IsNullOrWhiteSpace($cand) -and (Test-Path -LiteralPath (Join-Path $cand "scripts\windows"))) {
            return $cand
        }
    }
    return Get-WslDevtools2Path "devtools2"
}

# 파일을 UTF-8 로 읽어 스크립트블록으로 실행합니다 (PS 5.1·7 공통, 인자는 해시테이블로 — 배열 스플래팅은 이름이 바인딩되지 않음)
#   -Nested: 마스터가 하위 단계로 부를 때 — 실행하는 동안 Test-Dt2Nested 가 참(위 Write-Step·Write-Dt2Rule 설명)
function Invoke-Dt2LocalScript {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [hashtable]$Arguments = @{},
        [switch]$Nested
    )
    $content = [System.IO.File]::ReadAllText($Path, [System.Text.UTF8Encoding]::new($false))
    $prevNested = $global:DT2_NESTED
    if ($Nested) { $global:DT2_NESTED = $true }
    try {
        & ([scriptblock]::Create($content)) @Arguments
    } finally {
        $global:DT2_NESTED = $prevNested
    }
}

# 승격 창에 다시 지정할 환경 변수를 명령 앞에 붙일 글로 만듭니다(없으면 빈 글).
#   쓰는 곳: 아래 Get-ElevatedRelaunchCommand · install.ps1 맨 앞의 승격
function Get-Dt2ElevationEnvPrefix {
    # 계정 사용 방식(DT2_KEEP_ACCOUNT=y|n)과 Bitwarden 항목 이름(BW_DEFAULT_PAT_ITEM)도 명령 안에서 다시 지정합니다.
    #   승격 창은 이 창의 환경 변수를 물려받지 않아, 예전에는 일회성(n)으로 실행해도 승격된 설치가 그 값을 몰라
    #   GitHub 로그인 연결(PAT 저장)을 기본값 Y 로 물었습니다(install.ps1 맨 앞 승격과 같은 처리).
    #   명령 문자열에 들어가므로 계정 사용 방식은 y/n 한 글자로만 받고, 명령 전체가 -Command "…" 의 큰따옴표 안에 들어가므로
    #   큰따옴표가 든 항목 이름은 넘기지 않습니다(그때는 기본값으로 물음).
    $envPrefix = ''
    if ($env:DT2_KEEP_ACCOUNT -match '^[YyNn]') {
        $envPrefix += "`$env:DT2_KEEP_ACCOUNT='$($env:DT2_KEEP_ACCOUNT.Substring(0, 1).ToLower())'; "
    }
    if (-not [string]::IsNullOrEmpty($env:BW_DEFAULT_PAT_ITEM) -and $env:BW_DEFAULT_PAT_ITEM -notmatch '"') {
        $envPrefix += "`$env:BW_DEFAULT_PAT_ITEM='$($env:BW_DEFAULT_PAT_ITEM -replace "'", "''")'; "
    }
    return $envPrefix
}

function Get-ElevatedRelaunchCommand {
    param(
        [string]$RepoScriptPath = '',
        [string]$ScriptFilePath = '',
        [System.Collections.IDictionary]$Parameters = $null,
        [string]$OnlineUrl = ''
    )
    $q = { param($s) "'" + ([string]$s -replace "'", "''") + "'" }
    $argText = ''
    if ($Parameters) {
        foreach ($k in $Parameters.Keys) {
            $v = $Parameters[$k]
            if ($v -is [bool] -or $v -is [System.Management.Automation.SwitchParameter]) {
                if ([bool]$v) { $argText += " -$k" }
            } elseif (-not [string]::IsNullOrEmpty([string]$v)) {
                $argText += " -$k " + (& $q $v)
            }
        }
    }
    $envPrefix = Get-Dt2ElevationEnvPrefix
    if (-not [string]::IsNullOrEmpty($OnlineUrl)) {
        $invoke = "& ([scriptblock]::Create((Invoke-RestMethod -Uri $(& $q $OnlineUrl) -Headers @{ 'Cache-Control' = 'no-cache, no-store, must-revalidate'; 'Pragma' = 'no-cache' } -ErrorAction Stop)))$argText"
        $prefix = $envPrefix
    } else {
        if ([string]::IsNullOrEmpty($ScriptFilePath)) {
            $ScriptFilePath = Join-Path (Get-Dt2RepoRoot) ($RepoScriptPath -replace '/', '\')
        }
        $invoke = "& ([scriptblock]::Create([System.IO.File]::ReadAllText($(& $q $ScriptFilePath), [System.Text.UTF8Encoding]::new(`$false))))$argText"
        # 승격 창이 부모의 환경 변수를 물려받는다고 기대하지 않고 저장소 경로를 명령 안에서 다시 지정합니다.
        # 저장소 경로 = 파일 경로에서 \scripts\windows\ 앞부분 (dev-env·autohotkey·하위 폴더 모두 같은 규칙)
        $repoRoot = if ($ScriptFilePath -match '^(.*?)\\scripts\\windows\\') { $Matches[1] } else { Get-Dt2RepoRoot }
        $prefix = "`$env:DT2_REPO_WIN = $(& $q $repoRoot); $envPrefix"
    }
    return "$prefix" + "try { $invoke } finally { Write-Host ''; try { `$Host.UI.RawUI.FlushInputBuffer() } catch { }; [void](Read-Host '엔터(Enter) 키를 누르면 이 관리자 창을 닫습니다') }"
}

function Start-ElevatedRelaunch {
    param(
        [string]$RepoScriptPath = '',
        [string]$ScriptFilePath = '',
        [System.Collections.IDictionary]$Parameters = $null,
        [string]$OnlineUrl = ''
    )
    $cmd = Get-ElevatedRelaunchCommand -RepoScriptPath $RepoScriptPath -ScriptFilePath $ScriptFilePath -Parameters $Parameters -OnlineUrl $OnlineUrl
    try {
        Start-Process powershell.exe -ArgumentList "-NoProfile -ExecutionPolicy Bypass -Command `"$cmd`"" -Verb RunAs -ErrorAction Stop
    } catch {
        Write-Warn "관리자 권한으로 다시 실행하지 못했습니다(UAC 취소 등): $($_.Exception.Message)"
    }
}

# ==============================================================================
# WSL UNC 공유 경로 탐색 헬퍼 (\\wsl.localhost 및 \\wsl$ 호환)
# ==============================================================================
# Windows 11/10 관리자 권한 세션이나 환경에 따라 \\wsl.localhost 가 인식되지 않고
# \\wsl$ 만 인식되는 경우가 빈번합니다. 실제 접근 가능한 UNC 루트를 찾아 반환합니다.
function Get-WslUncRoot {
    param([string]$Distro)
    if ([string]::IsNullOrEmpty($Distro)) { return "" }
    $candidates = @("\\wsl$\$Distro", "\\wsl.localhost\$Distro")
    foreach ($cand in $candidates) {
        if (Test-Path $cand) {
            return $cand
        }
    }
    # 접근 확인이 안 되더라도 관리자 권한 호환성이 더 높은 \\wsl$ 를 기본값으로 반환
    return "\\wsl$\$Distro"
}

# WSL 내부의 _devtools2 디렉터리 경로 반환 (\\wsl$ 및 \\wsl.localhost 자동 탐지)
function Get-WslDevtools2Path {
    # -DistroOnly: $env:DEVTOOLS2 를 보지 않고 배포판 안의 저장소만 찾는다(시작 스크립트가 방금 받은 체크아웃을 실행할 때)
    param([string]$Distro, [switch]$DistroOnly)
    if (-not $DistroOnly -and $env:DEVTOOLS2 -and (Test-Path $env:DEVTOOLS2)) {
        return $env:DEVTOOLS2
    }
    if (-not [string]::IsNullOrEmpty($Distro)) {
        $candidates = @(
            "\\wsl$\$Distro\var\opt\_devtools2",
            "\\wsl.localhost\$Distro\var\opt\_devtools2"
        )
        foreach ($cand in $candidates) {
            if (Test-Path $cand) {
                return $cand
            }
        }
    }
    return "\\wsl$\$Distro\var\opt\_devtools2"
}

# ==============================================================================
# WSL Interop (binfmt_misc) 등록 헬퍼
# ==============================================================================
# Windows .exe 바이너리 실행 시 Exec format error 방지
function Register-WslInterop {
    param([string]$Distro)
    if ([string]::IsNullOrEmpty($Distro)) { return }
    wsl.exe -d $Distro -u root -- bash -c "mkdir -p /etc/binfmt.d /usr/lib/binfmt.d && echo ':WSLInterop:M::MZ::/init:PF' > /etc/binfmt.d/WSLInterop.conf && echo ':WSLInterop:M::MZ::/init:PF' > /usr/lib/binfmt.d/WSLInterop.conf && ([ -f /proc/sys/fs/binfmt_misc/register ] && echo ':WSLInterop:M::MZ::/init:PF' > /proc/sys/fs/binfmt_misc/register 2>/dev/null || true)" 2>$null
}
