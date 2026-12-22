# 發行版支援矩陣

本文列出 mirrorctl 支援的發行版版本、各自管理的檔案與鏡像站路徑上的差異。查證日期：2026-11-29。內容在容器映像中確認或查證過上游原始檔，尚未確認的部分標為「未驗證」；容器映像的預設值不一定等於安裝程式或雲端映像的結果。

## 1. 支援範圍

| 發行版              | `ID`                  | 現行版本            | 停止支援版本 | Backend    |
| ------------------- | --------------------- | ------------------- | ------------ | ---------- |
| Debian              | `debian`              | 12、13              | 10、11       | apt        |
| Ubuntu              | `ubuntu`              | 22.04、24.04、26.04 | 18.04、20.04 | apt        |
| Rocky Linux         | `rocky`               | 8、9、10            | —            | dnf4       |
| AlmaLinux           | `almalinux`           | 8、9、10            | —            | dnf4       |
| CentOS Stream       | `centos`              | 9、10               | 8            | dnf4       |
| CentOS Linux        | `centos`              | —                   | 7、8         | yum / dnf4 |
| Fedora              | `fedora`              | 44、45              | 42、43       | dnf5       |
| Arch Linux          | `arch`                | rolling             | —            | pacman     |
| openSUSE Leap       | `opensuse-leap`       | 16.0、16.1          | 15.6         | zypper     |
| openSUSE Tumbleweed | `opensuse-tumbleweed` | rolling             | —            | zypper     |
| Alpine              | `alpine`              | 3.22、3.23、3.24    | 3.20、3.21   | apk        |

**不支援**，偵測到就拒絕：

| 對象                                                              | 原因                                                                                                                 |
| ----------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------- |
| RHEL                                                              | 沒有可切換的公開官方套件庫：BaseOS 與 AppStream 隨訂閱提供，`redhat.repo` 由 subscription-manager 產生並覆蓋手動修改 |
| EPEL 以外的第三方套件庫                                           | 只處理發行版官方套件庫；既有設定原樣保留                                                                             |
| Linux Mint、Kali、Manjaro、Oracle Linux、Raspberry Pi OS 等衍生版 | 需要各自的模板                                                                                                       |
| Arch Linux ARM                                                    | 沒有官方容器映像可驗收                                                                                               |
| Debian testing / sid、Ubuntu 非 LTS 版本                          | 範圍外                                                                                                               |
| 表中未列的版本                                                    | 未知版本一律拒絕                                                                                                     |

## 2. 各發行版重點

### Debian

| 項目       | 內容                                                                                                                                                        |
| ---------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------- |
| 管理檔案   | 12、13 映像：`sources.list.d/debian.sources`；11 映像：`sources.list`。以**實際存在的內容**判斷，不以版本號推定                                             |
| 安裝程式   | [寫 one-line 的 `sources.list`](https://salsa.debian.org/installer-team/apt-setup/-/blob/master/generators/50mirror)，含 `deb-src` 行，主機是安裝時選的鏡像 |
| 雲端映像   | [使用 `mirror+file:`](https://salsa.debian.org/cloud-team/debian-cloud-images/-/tree/master/config_space/13/files/etc/apt)                                  |
| 路徑鍵     | `debian`、`debian-security`                                                                                                                                 |
| Suites     | `<codename>`、`-updates`、`-backports`、`-security`；Debian 10 的安全性 suite 是 `buster/updates`                                                           |
| Components | `main contrib non-free`，12 起多了 `non-free-firmware`；依現況沿用                                                                                          |
| 金鑰       | 12：`debian-archive-keyring.gpg`；13：`debian-archive-keyring.pgp`。沿用現有 `Signed-By`                                                                    |

### Ubuntu

| 項目       | 內容                                                                                                                        |
| ---------- | --------------------------------------------------------------------------------------------------------------------------- |
| 管理檔案   | 24.04、26.04：`sources.list.d/ubuntu.sources`；22.04：`sources.list`（同一 suite 拆成多行）                                 |
| 安裝程式   | [可使用國家鏡像](https://github.com/canonical/subiquity/blob/main/subiquity/models/mirror.py)（如 `tw.archive.ubuntu.com`） |
| 雲端映像   | cloud-init 以[樣板](https://github.com/canonical/cloud-init/blob/main/templates/sources.list.ubuntu.deb822.tmpl)產生來源檔  |
| 路徑鍵     | amd64 用 `ubuntu`；arm64 在 22.04、24.04 用 `ubuntu-ports`，**26.04 預設用 `ubuntu`**                                       |
| Components | `main restricted universe multiverse`                                                                                       |
| 金鑰       | `ubuntu-archive-keyring.gpg`                                                                                                |
| 未驗證     | 26.04 上 armhf、riscv64 等架構的預設路徑                                                                                    |

### Rocky Linux

| 項目     | 內容                                                                                                                                             |
| -------- | ------------------------------------------------------------------------------------------------------------------------------------------------ |
| 管理檔案 | 8：13 個分檔（`Rocky-BaseOS.repo` 等）；9、10：`rocky.repo`、`rocky-addons.repo`、`rocky-devel.repo`、`rocky-extras.repo`、`rocky-security.repo` |
| 預設啟用 | `baseos`、`appstream`、`extras`                                                                                                                  |
| 官方來源 | `mirrorlist=`，9、10 的網址帶 `$rltype`，8 沒有                                                                                                  |
| 金鑰     | 8：`RPM-GPG-KEY-rockyofficial`；9、10：`RPM-GPG-KEY-Rocky-<主版本>`                                                                              |
| 路徑鍵   | `rocky`（各站為 `rocky` 或 `rockylinux`）                                                                                                        |
| 未驗證   | `security` 等停用中的套件庫在鏡像上的路徑                                                                                                        |

### AlmaLinux

| 項目     | 內容                                                                                                 |
| -------- | ---------------------------------------------------------------------------------------------------- |
| 管理檔案 | 8：`almalinux.repo`（baseos、appstream、extras）加 `-ha`、`-plus`、`-powertools` 等；9、10：每類一檔 |
| 架構差異 | 上游有 `nfv`、`rt`，arm64 映像沒有這些檔案                                                           |
| 預設啟用 | 10 的 `crb` 預設啟用，8、9 的 PowerTools / CRB 預設停用                                              |
| 官方來源 | `mirrorlist=https://mirrors.almalinux.org/mirrorlist/$releasever/<repo>`                             |
| 金鑰     | 8：`RPM-GPG-KEY-AlmaLinux`；9、10：`RPM-GPG-KEY-AlmaLinux-<主版本>`                                  |
| 路徑鍵   | `almalinux`                                                                                          |
| 未驗證   | AlmaLinux 10 的 x86_64_v2 路徑                                                                       |

### CentOS Stream

| 項目     | 內容                                                                                                             |
| -------- | ---------------------------------------------------------------------------------------------------------------- |
| 管理檔案 | `centos.repo`、`centos-addons.repo`                                                                              |
| 官方來源 | `metalink=`，使用 `$stream` 變數                                                                                 |
| 金鑰     | 9 為 `RPM-GPG-KEY-centosofficial`，10 為 `...-SHA256`；`extras-common` 用 `RPM-GPG-KEY-CentOS-SIG-Extras-SHA512` |
| 路徑鍵   | `centos-stream`；EOL 的 8 用 `centos-vault` 下的 `8-stream`                                                      |
| 未驗證   | TWDS 以外鏡像站的 `extras-common`（SIG 套件庫）路徑                                                              |

### EPEL

| 項目     | 內容                                                                                                                                                       |
| -------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------- |
| 範圍     | Rocky Linux、AlmaLinux、CentOS Stream 的 EPEL 8、9、10；安裝了 `epel-release` 才會處理                                                                     |
| 管理檔案 | `epel.repo`、`epel-testing.repo`；8 另有 `epel-modular.repo`、`epel-testing-modular.repo`，CentOS Stream 9 另有 `epel-next.repo`、`epel-next-testing.repo` |
| 預設啟用 | `epel`；CentOS Stream 9 另有 `epel-next`                                                                                                                   |
| 官方來源 | `metalink=https://mirrors.fedoraproject.org/metalink?repo=...`                                                                                             |
| 金鑰     | `RPM-GPG-KEY-EPEL-<主版本>`                                                                                                                                |
| 路徑鍵   | `epel`（常見目錄是 `epel`、`fedora-epel`、`fedora/epel`）                                                                                                  |
| 未驗證   | `testing`、`next` 與 `Modular` 套件庫在各鏡像站的收錄情形                                                                                                  |

是否切換的判定見[EPEL](architecture.md#epel)。

### CentOS Linux 7 / 8

- 原始設定已無法使用：`mirrorlist.centos.org` 無法解析。
- 只能使用 vault：`7.9.2009`、`8.5.2111`。模板以固定版本取代 `$releasever`。
- CentOS 7 非 x86_64 架構在 `altarch/7.9.2009/`，GPG 金鑰需包含該架構的金鑰。
- 路徑鍵 `centos-vault`，只有部分鏡像站提供。
- CentOS 7 是 Bash 4.2.46 與 yum。

### Fedora

| 項目           | 內容                                                                                                                                                |
| -------------- | --------------------------------------------------------------------------------------------------------------------------------------------------- |
| 原廠定義       | 42–44：`/etc/yum.repos.d/`；**45：`/usr/share/dnf5/repos.d/`**                                                                                      |
| 套件庫         | `fedora`、`updates`、`updates-testing`，及各自的 debug / source；`fedora-cisco-openh264` 維持官方                                                   |
| mirrorctl 寫入 | `/etc/dnf/repos.override.d/99-mirrorctl.repo`                                                                                                       |
| 官方來源       | `metalink=`                                                                                                                                         |
| 路徑           | `releases/$releasever/Everything/$basearch/os/`、`updates/$releasever/Everything/$basearch/`                                                        |
| 圖形化工具     | PackageKit 使用的舊版 libdnf 讀不到覆寫檔，Fedora 43 的 `libdnf-0.74.0-6` 起[已修正](https://bugzilla.redhat.com/show_bug.cgi?id=2354865)（未驗證） |
| 未驗證         | 非主要架構的路徑                                                                                                                                    |

### Arch Linux

- 管理檔案 `/etc/pacman.d/mirrorlist`，內容為 `Server = <mirror>/archlinux/$repo/os/$arch`。
- 官方備援：`https://geo.mirror.pkgbuild.com`。
- 不修改 `pacman.conf`。

### openSUSE

| 項目            | 內容                                                                                                                        |
| --------------- | --------------------------------------------------------------------------------------------------------------------------- |
| Leap 15.6       | `/etc/zypp/repos.d/*.repo`，網址在 `download.opensuse.org`；部分檔案不屬於任何套件                                          |
| Leap 16.0、16.1 | `.repo` 由 `openSUSE` service 產生（套件 `openSUSE-repos-Leap`），網址在 `cdn.opensuse.org`；service refresh 只保留啟用狀態 |
| Tumbleweed      | `/etc/zypp/repos.d/*.repo`；x86_64 在樹根之下，aarch64 用 `ports/aarch64/` 路徑                                             |
| 路徑鍵          | `opensuse`                                                                                                                  |
| 維持官方        | openh264、build service 的套件庫                                                                                            |
| 未驗證          | 安裝程式產生的套件庫名稱（判定依據是網址，不是名稱）；x86_64、aarch64 以外架構的路徑                                        |

### Alpine

| 項目     | 內容                                                                                                                    |
| -------- | ----------------------------------------------------------------------------------------------------------------------- |
| 管理檔案 | `/etc/apk/repositories`，預設 `dl-cdn.alpinelinux.org` 的 `main`、`community`；`repositories.d/*.list` 中的官方行也處理 |
| 路徑鍵   | `alpine`                                                                                                                |
| 未驗證   | 安裝程式 `setup-alpine` 的產物                                                                                          |

## 3. 停止支援版本

下列版本不再有一般安全更新，mirrorctl 照常支援，執行時[發出警告](architecture.md#7-系統偵測)。Fedora 以 `os-release` 的 `SUPPORT_END` 判斷，其他發行版的版本固定列在發行版模組中。

停止支援不代表官方檔案已經搬到封存站，而且各發行版的做法不同：

| 版本                    | 官方檔案的位置                                               | mirrorctl 的處理                              |
| ----------------------- | ------------------------------------------------------------ | --------------------------------------------- |
| Debian 11               | 主站與封存站都有；`bullseye-backports` 只在封存站            | 逐 suite 探測，目標缺少時改用封存站           |
| Debian 10               | 只在封存站                                                   | 同上                                          |
| Ubuntu 18.04、20.04     | 20.04 在主站與 ports 仍有，18.04 未驗證                      | 同上，封存站是 `old-releases.ubuntu.com`      |
| Fedora 42、43           | 42 只在封存站，官方 `metalink` 指向它；43 停止支援前仍在主站 | 鏡像缺少該版本時改用封存站                    |
| CentOS 7、8 與 Stream 8 | `vault.centos.org`                                           | 官方來源就是 vault，鏡像目錄是 `centos-vault` |
| openSUSE Leap 15.6      | 主站仍有                                                     | 沒有封存站備援，所選來源必須仍收錄            |
| Alpine 3.20、3.21       | 官方 CDN 仍有                                                | 同上                                          |

探測與改用封存站的細節見[探測與測速](architecture.md#93-探測與測速)與[各 Backend 的模板](architecture.md#85-各-backend-的模板)。

## 4. 鏡像站路徑

各站的目錄命名與收錄範圍不一致：Rocky Linux 有 `rocky` 與 `rockylinux` 兩種寫法；`debian-security`、`ubuntu-ports`、`centos-vault` 不是每站都有；openSUSE 的 `debug/`、`source/` 與 Tumbleweed 的 `ports/aarch64/` 只有少數站提供。因此[鏡像清單](architecture.md#91-鏡像清單)（[`data/mirrors/`](../data/mirrors/)）逐站、逐樹記錄路徑。

`npm run check-mirrors` 以仍受支援版本的中繼資料檔驗證每個路徑；停止支援版本是否還在鏡像上由套用前探測判斷。有的鏡像站對不存在的路徑也會回應（例如 TWDS 回應任何以 `/ubuntu*` 結尾的路徑），新增路徑時要確認它指向正確的目錄。鏡像站隨時可能調整目錄或停止收錄，清單需定期重新檢查。
