<p align="center">
  <img src="assets/logo.svg" alt="mirrorctl" width="380">
</p>

# mirrorctl

[English](../README.md) | **繁體中文**

Linux 鏡像站切換工具，在官方與鏡像站之間切換套件來源。單一的 Bash 腳本，不需要安裝。

官方套件庫速度緩慢或無法連線？使用 mirrorctl 切換到更穩定的鏡像站。

## 支援的系統

<div align="center">
  <table>
    <tr>
      <th align="left">發行版</th>
      <th align="center">支援版本</th>
    </tr>
    <tr>
      <td><a href="https://www.debian.org"><img align="absmiddle" src="assets/logos/debian.svg" alt="Debian" width="28" height="28"></a>&nbsp;Debian</td>
      <td align="center">10 ~ 13</td>
    </tr>
    <tr>
      <td><a href="https://ubuntu.com"><img align="absmiddle" src="assets/logos/ubuntu.svg" alt="Ubuntu" width="28" height="28"></a>&nbsp;Ubuntu</td>
      <td align="center">18.04 ~ 26.04（僅 LTS）</td>
    </tr>
    <tr>
      <td><a href="https://fedoraproject.org"><img align="absmiddle" src="assets/logos/fedora.svg" alt="Fedora" width="28" height="28"></a>&nbsp;Fedora</td>
      <td align="center">42 ~ 45</td>
    </tr>
    <tr>
      <td><a href="https://www.centos.org"><img align="absmiddle" src="assets/logos/centos.svg" alt="CentOS Linux" width="28" height="28"></a>&nbsp;CentOS Linux</td>
      <td align="center">7 ~ 8</td>
    </tr>
    <tr>
      <td><a href="https://www.centos.org/centos-stream/"><img align="absmiddle" src="assets/logos/centos-stream.svg" alt="CentOS Stream" width="28" height="28"></a>&nbsp;CentOS Stream</td>
      <td align="center">8 ~ 10</td>
    </tr>
    <tr>
      <td><a href="https://rockylinux.org"><img align="absmiddle" src="assets/logos/rocky.svg" alt="Rocky Linux" width="28" height="28"></a>&nbsp;Rocky Linux</td>
      <td align="center">8 ~ 10</td>
    </tr>
    <tr>
      <td><a href="https://almalinux.org"><img align="absmiddle" src="assets/logos/almalinux.svg" alt="AlmaLinux" width="28" height="28"></a>&nbsp;AlmaLinux</td>
      <td align="center">8 ~ 10</td>
    </tr>
    <tr>
      <td><a href="https://www.opensuse.org"><img align="absmiddle" src="assets/logos/opensuse.svg" alt="openSUSE" width="28" height="28"></a>&nbsp;openSUSE</td>
      <td align="center">Leap 15.6 ~ 16.1 / Tumbleweed</td>
    </tr>
    <tr>
      <td><a href="https://archlinux.org"><img align="absmiddle" src="assets/logos/arch.svg" alt="Arch Linux" width="28" height="28"></a>&nbsp;Arch Linux</td>
      <td align="center">滾動更新（x86_64）</td>
    </tr>
    <tr>
      <td><a href="https://www.alpinelinux.org"><img align="absmiddle" src="assets/logos/alpine.svg" alt="Alpine Linux" width="28" height="28"></a>&nbsp;Alpine Linux</td>
      <td align="center">3.20 ~ 3.24</td>
    </tr>
  </table>
</div>

上述範圍內已結束支援的版本也包含在內。衍生發行版與未列出的版本不在支援範圍內，見[發行版支援矩陣](distro-support.md)。

## 快速開始

直接從 GitHub 執行腳本，開啟全螢幕選單：

```bash
curl -fsSL https://github.com/hmes98318/mirrorctl/releases/latest/download/mirrorctl.sh | sudo bash
```

需要 Bash 4.2 以上；Alpine Linux 請先以 `apk add bash` 安裝。

## 使用方式

要執行單一指令，先下載腳本：

```bash
curl -fsSLO https://github.com/hmes98318/mirrorctl/releases/latest/download/mirrorctl.sh
```

```bash
# 讓 mirrorctl 選出附近回應最快、而且可用的鏡像站
sudo bash mirrorctl.sh apply --mirror auto

# 或是列出附近的鏡像站，包含回應時間與頻寬
bash mirrorctl.sh list

# 再依 ID 切換到清單中的鏡像站
sudo bash mirrorctl.sh apply --mirror twds

# 切回官方來源
sudo bash mirrorctl.sh apply --mirror official

# 還原最近一次的變更
sudo bash mirrorctl.sh restore
```

`apply` 與 `restore` 會先顯示將要做的變更，寫入前會詢問。所有指令與參數，以及在腳本中使用的方式，見[使用說明](usage.md)。

## 文件

- [使用說明](usage.md)：執行需求、指令、參數與自動化
- [發行版支援矩陣](distro-support.md)：支援的版本與 mirrorctl 管理的檔案

## 參與開發

開發者與貢獻者請先閱讀[開發指南](development.md)，內容涵蓋開發環境、建置、容器測試與發佈。

關於系統架構設計，請閱讀[架構與設計](architecture.md)文件。

## 授權

[MIT](../LICENSE)
