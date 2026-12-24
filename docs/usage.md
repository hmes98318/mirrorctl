# 使用說明

本文說明如何取得與執行 mirrorctl、有哪些指令與參數，以及在自動化環境中使用時要注意的事。行為背後的設計與理由見[架構與設計](architecture.md)，支援的發行版與版本見[發行版支援矩陣](distro-support.md#1-支援範圍)。

## 執行需求

mirrorctl 需要 Bash 4.2 以上。Alpine 預設沒有 Bash，需先執行 `apk add bash`。依指令不同，還需要 root 權限、`curl` 或 `wget`、`flock` 與 CA 憑證；缺少時 mirrorctl 一開始就逐項列出缺少的軟體、附上可複製的安裝命令並結束，系統不會被改動（[各指令需要哪些](architecture.md#環境檢查)）。實體機與虛擬機通常都已具備；精簡的容器映像常缺少其中幾項，例如 Debian、Ubuntu 的官方映像沒有下載工具與 CA 憑證，需先安裝。

[停止支援的版本](distro-support.md#3-停止支援版本)仍可切換來源，執行時會警告它不再有一般安全更新。

## 取得與執行

下載網址指向 GitHub Release 的附檔：`releases/latest/download/` 永遠給最新發佈的版本，`releases/download/vX.Y.Z/` 給指定的版本，把 `vX.Y.Z` 換成要用的版本標籤。已發佈的版本不會再被修改，指定版本的網址每次下載到相同的內容，自動化與要求可重現的環境應使用它。腳本不會自我更新，換用新版就是重新下載。

直接執行並開啟互動選單：

```bash
curl -fsSL https://github.com/hmes98318/mirrorctl/releases/latest/download/mirrorctl.sh | sudo bash
```

只有 `wget` 的系統：

```bash
wget -qO- https://github.com/hmes98318/mirrorctl/releases/latest/download/mirrorctl.sh | sudo bash
```

指令與參數放在 `bash -s --` 之後。帶了任何參數就只在命令列執行，不開啟介面：

```bash
curl -fsSL https://github.com/hmes98318/mirrorctl/releases/latest/download/mirrorctl.sh | sudo bash -s -- apply --mirror auto
```

想先檢視內容時，下載腳本與 SHA256 檔，核對後再執行（核對能發現的問題見[版本管理](architecture.md#31-版本管理)）：

```bash
curl -fsSLO https://github.com/hmes98318/mirrorctl/releases/latest/download/mirrorctl.sh
curl -fsSLO https://github.com/hmes98318/mirrorctl/releases/latest/download/mirrorctl.sh.sha256
sha256sum -c mirrorctl.sh.sha256
sudo bash mirrorctl.sh
```

已安裝 [GitHub CLI](https://cli.github.com/) 時，可以進一步確認檔案出自這個儲存庫的 Release，標籤是 `bash mirrorctl.sh --version` 顯示的版本號前面加 `v`：

```bash
gh release verify-asset vX.Y.Z mirrorctl.sh --repo hmes98318/mirrorctl
```

mirrorctl 不安裝任何程式，用完刪除腳本即可，系統上只會留下備份。

## 互動選單

不帶任何參數執行時開啟全螢幕選單。主選單列出系統現在使用的來源與六個選項，按數字可以直接進入：

| 選項       | 作用                                             |
| ---------- | ------------------------------------------------ |
| `Auto`     | 切換到最快且跟得上官方來源的鏡像                 |
| `Switch`   | 從清單挑選鏡像                                   |
| `Official` | 切回官方來源                                     |
| `Status`   | 查看每個套件庫與它的來源                         |
| `Test`     | 量測鏡像速度與新舊，可直接切換到量測結果中的鏡像 |
| `Restore`  | 復原先前的變更                                   |

`Switch` 的清單由近到遠檢查鏡像，不等最慢的幾個：還沒回應的延遲顯示 `*`，在清單中按 `r` 重新檢查並等到全部回應。

寫入前會顯示變更摘要與差異並等待確認。以方向鍵或 `k`、`j` 移動，`Enter` 選取，`q` 或 `Esc` 返回。各畫面與完整按鍵見[互動介面](architecture.md#121-互動介面)。

## 指令與參數

```text
bash mirrorctl.sh <command> [options]
```

| 指令      | 作用                               |
| --------- | ---------------------------------- |
| `status`  | 顯示偵測到的系統與目前的套件來源   |
| `list`    | 列出附近鏡像的狀態、延遲與頻寬     |
| `test`    | 量測回應最快的附近鏡像的速度與新舊 |
| `apply`   | 把官方套件庫切換到鏡像，或切回官方 |
| `backups` | 列出之前各次寫入的備份             |
| `restore` | 把檔案還原到某次套用之前           |

互動選單、`apply`、`restore` 與 `backups` 需要 root（`--dry-run` 也是）；`status`、`list` 與 `test` 不需要（[權限](architecture.md#權限)）。

| 參數                                 | 作用                                                                               |
| ------------------------------------ | ---------------------------------------------------------------------------------- |
| `--mirror <id\|auto\|official\|url>` | `apply` 的目標：清單中的鏡像（ID 見 `list`）、自動選擇、官方來源，或自訂鏡像的網址 |
| `--security <official\|url>`         | 安全性更新使用的來源（Debian、Ubuntu）                                             |
| `--country <code>`                   | 指定所在國家，例如 `TW`（`list`、`test`，以及 `--mirror auto`）                    |
| `--all`                              | 列出所有國家的鏡像；`test` 逐一量測全部                                            |
| `--replace-url <url>`                | 網址相同或位於其下的條目也一起切換，可重複指定                                     |
| `--reset`                            | 重建發行版預設的官方來源，包含啟用狀態                                             |
| `--dry-run`                          | 顯示變更但不寫入                                                                   |
| `-y`、`--yes`                        | 不詢問直接套用或還原，只列出變更的檔案                                             |
| `-h`、`--help`                       | 顯示指令與參數                                                                     |
| `-V`、`--version`                    | 顯示版本                                                                           |

結束碼的意義見[結束碼](architecture.md#結束碼)。

## 常見操作

讓 mirrorctl 選鏡像。`--mirror auto` 在所在位置附近、支援本系統的鏡像中，依回應時間的順序查看更新時間並量下載速度，落後超過 7 天的不選；跟得上的排在落後幾天的之前，同樣新舊時選最快、而且套件管理器讀得了它的那一個。選到的鏡像用不了就改選下一個，附近的都用不了再找清單中其他鏡像，全部用不了才失敗，系統不會被改動。不會等慢的鏡像：已經找到快的就停止量測。每次執行都重新選，選到的結果可能與上一次不同；要固定使用某個鏡像，就自己從清單挑，指定它的 ID（[自動選擇](architecture.md#自動選擇)）。先預覽變更，再切換：

```bash
sudo bash mirrorctl.sh apply --mirror auto --dry-run
```

```bash
sudo bash mirrorctl.sh apply --mirror auto
```

自己挑時，先列出所在國家附近的鏡像與它們的[延遲與頻寬](architecture.md#92-所在位置延遲與排序)，或進一步測速：

```bash
bash mirrorctl.sh list --country TW
```

```bash
bash mirrorctl.sh test --country TW
```

`test` 的 `UPDATED` 是鏡像最後一次更新的時間，`STATUS` 是與官方來源比較的結果（[判定方式](architecture.md#鏡像新鮮度)）：

| `STATUS`               | 意義                                       |
| ---------------------- | ------------------------------------------ |
| `✓ current`            | 落後不超過 24 小時                         |
| `! behind 3d`          | 落後 3 天                                  |
| `✗ behind 9d`          | 落後超過 7 天                              |
| `unknown`              | 讀不到鏡像的更新時間                       |
| `✗ incomplete`         | 缺少測速要下載的索引                       |
| `✗ missing` 等連線錯誤 | 沒有本系統的版本、憑證驗證失敗，或無法連線 |

再用 ID 預覽並切換到那個鏡像：

```bash
sudo bash mirrorctl.sh apply --mirror twds --dry-run
```

```bash
sudo bash mirrorctl.sh apply --mirror twds
```

切換到清單外的鏡像時，把網址交給 `--mirror`。網址要指向本系統的主要套件庫樹，例如 Debian 的 `debian` 目錄、Fedora 含有 `releases/` 與 `updates/` 的目錄；其他套件庫樹的條目使用官方來源（[鏡像清單](architecture.md#91-鏡像清單)）。Debian 的安全性更新也要換時，另以 `--security` 指定：

```bash
sudo bash mirrorctl.sh apply --mirror https://mirror.example.com/debian --security https://mirror.example.com/debian-security
```

切回官方來源；再加上 `--reset` 會連啟用狀態一起回到發行版預設：

```bash
sudo bash mirrorctl.sh apply --mirror official
```

撤銷最近一次套用：

```bash
sudo bash mirrorctl.sh restore
```

`restore <id>` 撤銷那一次以及之後的所有套用，`restore 0001` 回到第一次套用之前，`<id>` 以 `backups` 查詢。還原放回的是備份中的檔案，不一定是官方來源（[切換、切回官方、還原](architecture.md#84-切換切回官方還原)）。每個備份目錄另有 `restore.sh`，不需要網路與 mirrorctl，只撤銷所屬備份的那一次寫入（[備份、寫入、還原](architecture.md#10-備份寫入還原)）。

## 切換時保留的內容

mirrorctl 只替換認得出是官方的條目，第三方套件庫與其他內容原樣保留。Rocky Linux、AlmaLinux 與 CentOS Stream 上已安裝的 EPEL 例外，會跟著一起切換；鏡像沒有 EPEL 或它落後超過 7 天時，EPEL 維持官方來源（[EPEL](architecture.md#epel)）。指向清單外主機、或清單主機上未宣告路徑的條目，即使看起來像官方套件庫也會保留並警告；要一起切換時，以警告印出的 `--replace-url` 指定（[官方條目判定與內容保留](architecture.md#83-官方條目判定與內容保留)）。互動選單不接受參數，這類條目要在命令列切換。要修改的檔案是符號連結時，mirrorctl 中止且不變更系統。

自訂鏡像決定系統看得到哪些套件，只使用信任的鏡像。

## 在自動化中使用

CI、`docker build` 等沒有終端機的環境以指令與參數操作：

- 加上 `--yes` 不詢問直接套用或還原。輸出只列出變更的檔案，要看差異改用 `--dry-run`。
- 沒有 CA 憑證時，`list` 與 `test` 一開始就中止，`apply` 在憑證無法驗證時中止。安裝 `ca-certificates`（Debian、Ubuntu 的官方來源走 HTTP，沒有憑證也能安裝）；只是 `apply` 時，也可以把 `http://` 開頭的鏡像網址交給 `--mirror`，套件簽章照常檢查。
- 伺服器與容器常用 UTC，判斷不出所在國家。`list` 與 `test` 可用 `--country` 指定，容器也可以用 `docker run -e TZ=Asia/Taipei` 設定時區（[所在位置](architecture.md#92-所在位置延遲與排序)）。
- cloud-init 可能在以這台機器的映像啟動的新執行個體上重寫 apt 來源。`--yes` 只警告；要讓 mirrorctl 關閉這個行為，需在終端機或選單中回答詢問（[系統偵測](architecture.md#7-系統偵測)）。
- 套件快取與備份留在系統上，在意映像大小時自行清除。

在 Dockerfile 中使用時，先安裝映像缺少的工具，例如 Debian：

```dockerfile
FROM debian:13
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates curl
COPY mirrorctl.sh /tmp/mirrorctl.sh
RUN bash /tmp/mirrorctl.sh apply --mirror twds --yes
```
