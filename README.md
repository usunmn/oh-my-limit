# Oh My Limit

Codex, Claude, Antigravity(agy), OpenCode 사용량을 메뉴바에서 보여주는 네이티브 macOS 앱입니다.
SwiftUI와 AppKit으로 만들었고 사용량 조회에는 [CodexBarCore](https://github.com/steipete/CodexBar)를 내장합니다.

- 계정마다 5시간·주간·모델별 한도의 **사용한 비율**과 초기화 시각을 표시합니다.
- 서비스별 기본 계정 하나를 조회합니다.
- 기존 로그인 상태를 사용합니다. 서비스별 인증 처리는 내장 라이브러리가 담당합니다.

## 설치

Apple Silicon Mac, macOS 14 이상이 필요합니다. 터미널에서 한 줄로 최신 릴리스를
`/Applications`에 설치합니다.

```sh
curl -fsSL https://raw.githubusercontent.com/usunmn/oh-my-limit/main/scripts/install.sh | bash
```

설치하면 `oml` 명령도 `~/.local/bin`에 함께 설치됩니다.

```sh
oml update      # 새 버전이 있으면 받아서 교체하고 앱을 다시 엽니다
oml version     # 설치된 버전과 최신 버전
oml uninstall   # 앱, 계정 데이터, 키체인 로그인 정보, 설정, oml을 모두 지웁니다 (확인 후)
```

`oml`을 찾을 수 없다고 나오면 `~/.local/bin`이 PATH에 없는 것입니다. 설치 스크립트가
안내하는 한 줄을 실행하거나, 위의 `curl` 설치 명령을 다시 실행해도 업데이트됩니다.

앱도 실행하고 조금 뒤, 그 뒤로는 하루에 한 번 새 릴리스를 확인합니다. 새 버전이 있으면 메뉴바 패널에
**업데이트** 버튼이 나타납니다. 누르면 `oml update`와 같은 설치 스크립트가 서명을 확인하고 앱을 교체한 뒤 다시 엽니다.

터미널을 쓰지 않는다면 [Releases](https://github.com/usunmn/oh-my-limit/releases)에서
`OhMyLimit-macOS-arm64.zip`을 받아 압축을 풀고 `OhMyLimit.app`을 `Applications`로 옮깁니다.
이 앱은 Apple 공증을 받지 않았으므로 브라우저로 받은 앱은 첫 실행이 차단될 수 있습니다.
그때는 **시스템 설정 → 개인정보 보호 및 보안 → 그래도 열기**로 허용합니다.

## 처음 실행

메뉴바의 계기판 아이콘을 클릭합니다. Dock에는 표시되지 않습니다.
처음 정상 실행할 때 macOS 로그인 항목으로 등록되어 다음 로그인부터 자동으로 실행됩니다.
앱 설정의 **로그인 시 실행** 또는 **시스템 설정 → 일반 → 로그인 항목 및 확장 프로그램**에서
끌 수 있습니다.

## 계정 연결

**CodexBar 앱이나 CLI를 설치할 필요가 없습니다.** **설정 → 계정 추가**에서 서비스를 선택하고 연결합니다.

- Codex와 Claude는 CodexBarCore의 자동 조회를 사용합니다. Codex CLI와 Claude Code에서 먼저 로그인하세요.
  Claude 자동 조회가 반복해서 실패하면 **설정 → 일반 → Claude Code로 조회**를 켜 보세요.
  이 옵션은 백그라운드에서도 Claude Code를 실행하며 키체인 접근 요청이 나타날 수 있습니다.
  메뉴를 직접 열면 인증 등의 문제로 실패한 Claude 자동 조회를 한 번 다시 시도합니다.
- Antigravity는 공식 `agy` 1.5.22 이상을 설치하고 터미널에서 `agy`로 로그인하세요.
  [공식 CLI 조회 경로](https://github.com/steipete/CodexBar/blob/1a9a8cba8b445d351b10a263bbe7317e8b0cd486/docs/antigravity.md)로
  `agy usage --json`만 사용합니다. 실패해도 내부 서버, 직접 Google OAuth, 프롬프트 방식은 사용하지 않습니다.
- OpenCode Go는 OpenCode CLI에서 로그인하면 5시간·주간·월간 한도 중 서버가 제공하는 항목을 자동 조회합니다.
  앱 환경에 `OPENCODE_API_KEY`가 설정되어 있으면 해당 키가 우선합니다. 그 외에는
  `opencode api GET /api/experimental/usage/limits`로 현재 워크스페이스의 Go 한도를 확인합니다.
  명령을 지원하지 않거나 한도가 없으면 CodexBarCore의 Go API 조회를 시도합니다. 로컬 지출 추정치는 사용하지 않습니다.
  CLI 로그인이나 API 키가 없으면 기존 웹 조회를 사용합니다. Zen 종량제는 브라우저에서 `opencode.ai`에 로그인하세요.
  지출 한도가 없으면 비용만 표시합니다.

기존 직접 로그인 계정은 설정에만 남고 자동·수동 조회가 중단됩니다. 새 연결을 추가한 뒤
필요하면 **연결 해제 (앱 인증 삭제)**로 이전 항목과 해당 앱의 키체인 인증을 삭제하세요.
기존 로컬 Antigravity 연결은 새 CLI 방식으로 조회됩니다. 새 연결을 해제해도 각 서비스의 로그인은 유지됩니다. 기본 계정을 바꾸면 같은 연결의 기록에 이어서 표시됩니다.
기록을 분리하려면 계정을 바꾸기 전에 연결을 해제하고 새로 연결하세요.

## 화면 보기

- 패널 위쪽의 링은 계정별 **사용한 비율**이고, 링 아래에 계정 이름과 기준 시간창이 표시됩니다.
  링을 누르면 그 계정의 시간창별 사용량과 초기화 시각이 아래에 나옵니다.
- 메뉴바에는 연결 순서대로 최대 4개 계정의 **서비스 로고와 사용률**이 표시됩니다.
  나머지나 폭(240 pt)에 들어가지 않는 계정은 `+N`으로 묶이고, 계정이 없으면 게이지 아이콘만 보입니다.
  계정 이름은 메뉴바에 마우스를 올리거나 패널을 열면 보입니다.
- 민트색은 정상, 주황색은 80% 이상, 빨간색은 95% 이상입니다.
- `—`는 미확인·미제공이거나 초기화 시각이 지난 값, `~`는 오래됐거나 조회에 실패한 마지막 값입니다.
- 새로고침은 패널 위쪽, 연결 해제는 선택한 계정의 **…** 메뉴에 있습니다.
- 한도가 2개 이상인 계정은 설정의 계정 아래 **표시할 한도**에서 보고 싶은 한도만 고를 수 있습니다.
  메뉴바와 링도 고른 한도 안에서 기준 값을 정하고, 패널에는 숨긴 개수가 표시됩니다.
  고른 한도가 서버 응답에서 모두 사라지면 전체를 다시 보여 줍니다.
  Antigravity의 한도는 모델별이 아니라 묶음별입니다(Gemini, Claude + GPT 공용, Gemini (Argon) 등).
  예를 들어 Opus와 Sonnet, GPT는 같은 Claude + GPT 한도를 함께 씁니다.
- 선택한 계정의 **7일 기록**을 누르면 최근 7일 동안 한도별 사용률이 선 그래프로 펼쳐져, 언제 많이 썼는지 볼 수 있습니다.
  처음에는 접혀 있고 패널을 닫으면 다시 접힙니다. 기록은 앱이 켜져 있는 동안 조회할 때마다 쌓입니다.
- 패널은 시스템의 밝게/어둡게 모드를 따르며, macOS 26 이상에서는 Liquid Glass로 표시됩니다.

## 표시와 갱신

- 메뉴바와 링은 주간 한도를 우선 표시합니다.
  - Codex는 본 모델 한도만 사용하며, reserve·추가 모델 수치로 대체하지 않습니다.
  - Claude는 전체 주간 한도를, 없으면 5시간 한도를 표시합니다. 모델별 한도로 대체하지 않습니다.
  - Antigravity는 알려진 주간 한도 중 가장 많이 사용한 값을, 없으면 다른 알려진 한도를 표시합니다.
- 서버가 준 시간창만 표시하고, 시간창 길이를 추측해서 만들지 않습니다. 모델별·추가 한도도
  별도 행으로 보여줍니다. Antigravity가 새로운 종류의 한도를 보내도 버리지 않고 표시합니다.
- CodexBarCore가 사용량을 알 수 없다고 표시한 한도는 **알 수 없음**으로 표시합니다.
- 초기화 시각이 지나도 잔여량이 복원됐다고 가정하지 않습니다.
- 정상일 때 Codex는 약 1분, Claude, Antigravity, OpenCode는 5분마다 확인합니다.
  Claude Code에서 받은 값은 백그라운드에서 15분마다 확인하며, 메뉴를 직접 열면 5분부터 갱신합니다. 메뉴를 열거나
  잠자기에서 돌아오면 이 주기에 따라 오래된 값을 갱신합니다.
- 실패하면 마지막 성공값을 유지하고 자동 재시도 간격을 최대 15분까지 늘립니다.
  중복 요청은 합치며, 수동 새로고침은 재시도 대기를 건너뜁니다.

## 인증과 데이터

- 앱에 내장된 CodexBarCore가 사용량을 조회합니다. 사용 중인 설정에 따라 브라우저나 키체인 접근을 요청할 수 있습니다.
- Oh My Limit의 사용량 캐시에는 원본 응답과 인증 토큰을 저장하지 않습니다.
- 계정 목록과 마지막 사용량은 사용자 전용 권한으로 다음 위치에 저장합니다. 캐시에는 계정
  이메일이 포함될 수 있습니다.

  ```text
  ~/Library/Application Support/OhMyLimit/
    accounts.json                  # 계정 목록 (버전 3)
    snapshots/<account UUID>.json  # 계정별 마지막 사용량
    usage-history.json             # 최근 7일 사용률 기록
  ```

  사용률 기록은 이 Mac에만 저장하며 계정 UUID, 한도 ID, 시각, 비율만 담고 이메일·이름·토큰은 넣지 않습니다.
  7일이 지난 값과 연결을 해제한 계정의 기록은 지웁니다.

  캐시는 연결 UUID, 경로, 서비스, 연결 방식이 일치할 때 복원합니다.

## 제거하기

`oml uninstall`을 실행하면 아래 항목을 한 번에 지웁니다. 직접 지우려면:

1. 앱 설정에서 **로그인 시 실행**을 끄거나 **시스템 설정 → 일반 → 로그인 항목 및 확장 프로그램**에서 Oh My Limit을 제거합니다.
2. 메뉴바의 Oh My Limit을 종료하고 `/Applications/OhMyLimit.app`을 삭제합니다.
3. (선택) 계정 목록, 마지막 사용량, 7일 기록: `~/Library/Application Support/OhMyLimit/` 폴더를 삭제합니다.
4. (선택) 로그인 토큰: 키체인 접근 앱에서 서비스 이름이 `local.ohmylimit.codex.oauth`,
   `local.ohmylimit.claude.oauth`, `local.ohmylimit.antigravity.oauth`인 항목을 삭제합니다.
5. (선택) 앱 환경설정: `defaults delete local.ohmylimit.app`을 실행합니다.

## 개발

Swift 6.2 이상이 포함된 Xcode 또는 Command Line Tools가 필요합니다. 첫 빌드 시 SwiftPM이 고정된 CodexBar 소스와 의존성을 가져옵니다.

```sh
xcode-select --install          # Command Line Tools가 없을 때만
git clone https://github.com/usunmn/oh-my-limit.git
cd oh-my-limit
./scripts/test.sh               # 테스트
./scripts/build-app.sh          # dist/OhMyLimit.app
open dist/OhMyLimit.app
```

저장소에는 계정 정보나 인증 토큰이 없고, 테스트도 실제 계정이나 네트워크를 쓰지 않습니다.
네 서비스의 조회 경로와 사용량 변환, 취소, 캐시와 재시도를 검증합니다.

### 서명과 키체인

`build-app.sh`는 `Oh My Limit Dev`라는 코드 서명 인증서가 키체인에 있으면 그것으로, 없으면
임시(ad-hoc)로 서명합니다. 어느 쪽이든 Apple Team ID가 없으므로 macOS 로그인 키체인은 각 항목을
빌드의 코드 해시(`cdhash`)에 묶습니다. 그래서 새로 빌드한 앱은 기존 항목을 읽을 때 항목마다 한 번
허용을 묻습니다. Team ID 없이는 최신 데이터 보호 키체인도 쓸 수 없습니다(`errSecMissingEntitlement`).
업데이트 뒤에도 묻지 않게 하려면 Apple Developer Program의 Developer ID로 서명해야 합니다.

### 릴리스

```sh
gh workflow run release.yml     # main에서 GitHub 릴리스 v<버전> 생성 또는 갱신
```

Release 워크플로는 저장소 비밀값(`RELEASE_CERT_P12`, `RELEASE_CERT_PASSWORD`)의 `Oh My Limit Dev`
인증서를 임시 키체인에 넣고 `release.sh`를 실행합니다. `release.sh`는 앱을 빌드해 `install.sh`가
고정한 인증서로 서명됐는지와 dylib 주입을 막는지 확인한 뒤, `Resources/Info.plist`의 버전으로
릴리스를 만들어 설치 스크립트가 받는 `OhMyLimit-macOS-arm64.zip`을 올립니다. 인증서를 바꾸면
`install.sh`의 `REQUIREMENT`도 새 인증서의 SHA-1로 바꿔야 합니다.

### 확인용 도구

로컬 Antigravity 계정의 실제 조회 결과를 출력합니다. 이메일이나 토큰은 출력하지 않습니다.

```sh
BIN="$(xcrun swift build --show-bin-path)"
"$BIN/OhMyLimit" --probe-antigravity
```

사용량·오류·로그인 상태와 설정 화면을 밝게/어둡게 모드로 렌더링해 `dist/previews/`에 저장합니다.
미리보기 계정은 임시 폴더에만 만들고 실제 계정 목록에는 저장하지 않습니다.

```sh
bash scripts/capture-previews.sh
```

### 개발 참고

- Swift 6.4 Command Line Tools에는 SwiftUI의 새 `@State` 매크로 플러그인이 없어서,
  설정 입력은 `ObservableObject`/`StateObject`로 관리합니다.
- 기본 빌더는 증분 빌드 상태에 따라 `TestingMacros` 플러그인을 빠뜨릴 수 있습니다.
  `scripts/test.sh`는 도구 체인에 플러그인이 있으면 그 경로를 명시해 테스트를 실행합니다.

### 구성

- `Sources/OhMyLimitCore`: CodexBarCore 연동, 사용량 변환, 계정 저장, 조회 상태와 캐시
- `Sources/OhMyLimit`: 메뉴바, 팝오버, 설정, 화면 미리보기
- `Tests/OhMyLimitCoreTests`: 프로토콜과 계정·상태 회귀 테스트
- `scripts/`: 테스트, 빌드, 릴리스, 설치 스크립트
- `DESIGN.md`: 화면과 접근성 기준

## 라이선스

[MIT](LICENSE). 서비스 로고(LobeHub Icons)와 사용량 조회 로직 일부(oh-my-pi)의 출처와 라이선스는
`Resources/ThirdPartyNotices.md`에 있습니다.

OpenAI·ChatGPT·Codex, Anthropic·Claude, Google·Antigravity, OpenCode의 이름과 로고는 각 소유자의
상표입니다. 이 프로젝트는 비공식 프로젝트이며 이들 회사와 제휴하거나 보증을 받지 않았습니다.
로고는 연결된 서비스를 식별하는 용도로만 사용합니다.
