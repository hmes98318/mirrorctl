# 開發指南

本文給要修改 mirrorctl 或貢獻程式碼的人：如何準備開發環境、建置、測試、提交變更與發佈版本。系統的設計與理由見[架構與設計](architecture.md)，使用方式見[使用說明](usage.md)。

## 開發環境

需要下列工具：

- Node.js 24
- Docker，Engine API 1.48 以上
- ShellCheck 與 shfmt（CI 使用的版本記在 [`ci.yml`](../.github/workflows/ci.yml)）

取得原始碼後先安裝相依套件：

```bash
npm ci
```

原始碼的目錄配置與建置方式見[原始碼結構與建置](architecture.md#5-原始碼結構與建置)。

## 建置與試用

```bash
npm run build
```

產物是 `dist/mirrorctl.sh` 與它的 SHA256 檔，不進版控。對外發佈的檔案由 CI 在[發佈](#發佈版本)時建置。

mirrorctl 會改寫套件來源，因此只在用完即丟的 Docker 容器中執行，**不要在開發主機上執行 mirrorctl 或任何會修改套件來源的指令**。要手動試用建置結果，可以掛載 `dist/` 進容器開啟互動選單：

```bash
docker run --rm -it -e TZ=Asia/Taipei -v "$PWD/dist:/mirrorctl:ro" rockylinux/rockylinux:10 bash /mirrorctl/mirrorctl.sh
```

Debian、Ubuntu、Alpine 與 Arch 的官方映像缺少 mirrorctl 需要的軟體，試用時改用下一節建置的測試映像，名稱是 `mirrorctl-test/<版本>:<架構>`，例如 `mirrorctl-test/debian-13:arm64`。

## 測試

測試在發行版容器中執行建置後的腳本，分為樣本、端到端與故障三種[測試介面](architecture.md#15-測試)。第一次執行前準備容器映像：

```bash
npm run test-images
```

建置腳本並執行全部測試：

```bash
npm test
```

完整矩陣需要不少時間與流量，開發時通常只跑相關的部分：

| 指令                              | 範圍                                    |
| --------------------------------- | --------------------------------------- |
| `npm test -- --distro debian`     | 一個發行版的所有版本                    |
| `npm test -- --case ubuntu-24.04` | 一個版本                                |
| `npm test -- --seam fixtures`     | 一種測試介面                            |
| `npm test -- --all-platforms`     | amd64 與 arm64 都跑，預設只跑主機的架構 |

`npm run test-images` 接受相同的版本與架構篩選。其他選項以 `npm test -- --help` 查詢。

缺少映像的測試會顯示為略過；加上 `--require-images` 讓缺少映像視為失敗。每個版本都需要官方映像，有衍生映像的版本還需要測試映像，因為環境檢查的測試從官方映像啟動；`npm run test-images` 與 `--pull` 會兩者都準備。端到端測試連到真實的公開鏡像站與官方站，這些站台的變動或短暫故障也可能讓測試失敗。

## 提交變更

1. 新功能，或改變文件記載的架構、設計與行為時，先把 `docs/` 中的設計改成預期的樣子，再依文件實作。
2. mirrorctl 的行為變更要新增或更新受影響測試介面的測試，先寫失敗的測試，再寫讓它通過的最小實作。
3. 提交前執行下列指令，修正本次變更造成的所有問題，不以停用或忽略檢查的方式略過。

```bash
shfmt -w .
shfmt -d . && shfmt -f . | xargs shellcheck
npm test
npm run format
npm run verify
npm run build
```

`shfmt -w .` 與 `npm run format` 會修改檔案，`shfmt -d .`、ShellCheck 與 `npm run verify` 只做檢查。

提交訊息依 [Conventional Commits](https://www.conventionalcommits.org/en/v1.0.0/)，以英文撰寫，一個提交只包含一個邏輯變更。推送與來自 fork 的 Pull Request 由 GitHub Actions 執行相同的檢查與容器測試（[測試](architecture.md#15-測試)）。

本專案採 [MIT 授權](../LICENSE)，不可複製 GPL 授權專案的程式碼。

## 開發規範

規範以英文撰寫，是修改本專案時的依據：

| 文件                                                                    | 內容                                                       |
| ----------------------------------------------------------------------- | ---------------------------------------------------------- |
| [AGENTS.md](../AGENTS.md)                                               | 必讀規範、驗證指令、硬性限制、文件撰寫與提交訊息的完整規則 |
| [development-guidelines.md](standards/common/development-guidelines.md) | 通用的工程原則與工作流程                                   |
| [coding-style.md](standards/mirrorctl/coding-style.md)                  | Shell 與 TypeScript 的風格、工具與註解要求                 |
| [development.md](standards/mirrorctl/development.md)                    | 分發、鏡像清單、相容性、設計限制與開發工具                 |
| [testing.md](standards/mirrorctl/testing.md)                            | 測試範圍、測試介面、寫法與容器使用                         |
| [security-privacy.md](standards/mirrorctl/security-privacy.md)          | 簽章、網路存取、備份與認證資料的處理                       |

`docs/` 的開發文件以繁體中文撰寫，`AGENTS.md` 與 `docs/standards/` 以英文撰寫，程式輸出的訊息是英文。

## 鏡像清單

清單在 [`data/mirrors/`](../data/mirrors/)，每個地理區域一個檔案，欄位與收錄條件見[架構與設計](architecture.md#91-鏡像清單)。新增與更新鏡像站時以下列清單為來源：

| 來源               | 清單網址                                                 | 提供的資料                 |
| ------------------ | -------------------------------------------------------- | -------------------------- |
| Debian             | <https://www.debian.org/mirror/list>                     | 國家、營運單位、路徑       |
| Ubuntu             | <https://launchpad.net/ubuntu/+archivemirrors>           | 國家、營運單位、路徑、頻寬 |
| Rocky Linux        | <https://mirrors.rockylinux.org/mirrormanager/mirrors>   | 國家、營運單位、路徑、頻寬 |
| AlmaLinux          | <https://mirrors.almalinux.org/>                         | 國家、營運單位、路徑       |
| CentOS             | <https://mirrormanager.fedoraproject.org/mirrors/CentOS> | 國家、營運單位、路徑、頻寬 |
| Fedora             | <https://mirrormanager.fedoraproject.org/mirrors/Fedora> | 國家、營運單位、路徑、頻寬 |
| openSUSE           | <https://mirrors.opensuse.org/>                          | 國家、營運單位、路徑       |
| Arch Linux         | <https://archlinux.org/mirrorlist/>                      | 國家、路徑                 |
| Alpine Linux       | <https://mirrors.alpinelinux.org/>                       | 所在地、路徑、頻寬         |
| Cloudflare Mirrors | <https://cloudflaremirrors.com/>                         | 全球 CDN                   |

整理時注意：

- Debian 另有機器可讀的 <https://mirror-master.debian.org/status/Mirrors.masterlist>，Arch Linux 的同步狀態在 <https://archlinux.org/mirrors/status/json/>。
- CentOS 與 Fedora 的清單分頁顯示，網址加上 `?page_size=2000` 可一次取得全部。
- 一份清單只涵蓋一個發行版，同一站的其他套件庫要另外確認路徑；Cloudflare 首頁列出的也不是它提供的全部套件庫。
- 轉址到明文 HTTP 的套件庫樹不收：apt 拒絕這種轉址，其他套件管理器則會默默改用明文。`check-mirrors` 把它列為失敗；Cloudflare 的 Ubuntu 與 Alpine 路徑就是如此，因此只宣告它以 HTTPS 提供的樹。
- 清單沒有列出的路徑要另外確認指向正確的目錄（[鏡像站路徑](distro-support.md#4-鏡像站路徑)）。任何路徑都回應成功的站台通得過檔案檢查，靠讀不出索引日期才會失敗，沒有日期檢查的 `centos-vault` 分辨不出來。
- 同一台伺服器常以不同名稱出現在各清單，解析到相同位址的主機只收一個（發行版的官方國家鏡像名稱除外）。
- 頻寬依清單記錄並換算成 Mbit/s，各清單數值不同時取最大值，沒有任何清單提供時填 `-`。

以下列指令檢查每個宣告的套件庫樹，`--mirror <id>` 只檢查指定的鏡像站：

```bash
npm run check-mirrors
```

指令確認每棵樹提供支援版本的檔案，再讀取每棵樹的一個新鮮度檔，取出檔案內的日期與官方來源比較，落後超過 30 天或讀不出日期就列為失敗；封存樹 `centos-vault` 不比較日期。日期取自檔案內容而不是 HTTP 標頭，因為有站台對最新的索引回報多年前的 `Last-Modified`。官方專案有定時寫入的同步時間戳記時比時間戳記（Debian 的 `project/trace/master`、AlmaLinux 與 CentOS Stream 的 `TIME`、Arch 的 `lastsync`、Alpine 的 `last-updated`），因為索引本身可能超過 30 天沒有變動；其餘比現行版本中經常更新的索引：Debian 安全性來源的 `-security`、Ubuntu 的 `-updates`、Rocky 的 `AppStream`、Fedora 的 `updates/`、EPEL 9 的 `Everything`、openSUSE Tumbleweed 的 `oss`。Fedora 尚未發布版本的 `updates/` 是時間戳停在 2018 年的空套件庫，因此鏡像在版本發布後沒有同步時，會顯示落後數年。逾時、限流與暫時的錯誤要重查，不能直接當作[移除條件](architecture.md#91-鏡像清單)。

## 常見修改

發行版與鏡像站的變動由 `npm run check-mirrors` 發現；CI 只在有推送時執行，不會發現這類變動。

**發行版版本**：

1. 在 `src/distros/` 對應的模組中加入版本判定與該版本的官方套件庫資料。
2. 在 [`tests/support/matrix.ts`](../tests/support/matrix.ts) 加入測試案例；官方映像缺少軟體時，指定 `tests/images/` 的 Dockerfile。
3. 在 [`scripts/check-mirrors.ts`](../scripts/check-mirrors.ts) 更新用來驗證鏡像路徑與比較日期的版本。
4. 更新[發行版支援矩陣](distro-support.md#1-支援範圍)、根目錄 `README.md` 與 [`README_zh-TW.md`](README_zh-TW.md) 的版本表格。

支援全新的發行版時，還要在 `src/core/detect.sh` 加上分派；套件管理器不在現有 backend 之列時另寫一個 backend（[分層架構](architecture.md#4-分層架構)）。

**時區對照**：`data/time-zones.conf` 不手動編輯，由 IANA 時區資料庫重新產生：

```bash
npm run update-time-zones
```

## 發佈版本

使用者從 GitHub Release 取得腳本，而 Release 一經發布就不能再修改（immutable releases）。因此 CI 只負責把通過檢查與測試的檔案附到草稿，發布由維護者手動完成。

**第一次發佈前**，在儲存庫的 Settings 找到 Releases 區段，勾選 Enable release immutability。這個設定只影響之後發布的 Release，workflow 無法替它開啟。

發佈的步驟：

1. 以版本號執行發佈指令，`--dry-run` 只檢查前提並列出將要改變的內容：

   ```bash
   npm run release -- X.Y.Z
   ```

2. 指令建立發佈提交與標籤但不推送，依它印出的指令把分支與標籤一起推上去。
3. CI 在標籤上檢查並測試，通過後把 `mirrorctl.sh` 與 `mirrorctl.sh.sha256` 附到該標籤的草稿 Release，沒有草稿就建立一個（說明文字由 GitHub 自動產生）。想先寫好說明時，可以在推送前於 GitHub 的 Releases 頁面選擇該標籤，儲存成草稿；CI 會附到這份草稿。
4. 在 Releases 頁面確認草稿有兩個附檔，編輯說明後按 Publish release。也可以用 `gh release edit vX.Y.Z --draft=false` 發布。
5. 發布後，Release 頁面的標題下應標示 Immutable；`gh release verify vX.Y.Z` 也能驗證。沒有標示表示第一次發佈前的設定沒有生效，這個 Release 之後仍可被修改。

標籤上的 CI 失敗時，草稿沒有附檔，可以刪除草稿與標籤（`git push --delete origin vX.Y.Z` 與 `git tag -d vX.Y.Z`），修正後以同一個版本號重發。發布後標籤與附檔就不能再改，修正只能發下一個版本；Release 的說明文字仍可編輯。
