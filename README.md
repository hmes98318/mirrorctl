<p align="center">
  <img src="docs/assets/logo.svg" alt="mirrorctl" width="380">
</p>

# mirrorctl

**English** | [繁體中文](docs/README_zh-TW.md)

A Linux mirror switcher for moving package repositories between official sources and mirrors. Just one Bash script, nothing to install.

Official repos slow or unreachable? Use mirrorctl to switch to a more reliable mirror.

## Supported systems

<div align="center">
  <table>
    <tr>
      <th align="left">Distribution</th>
      <th align="center">Supported releases</th>
    </tr>
    <tr>
      <td><a href="https://www.debian.org"><img align="absmiddle" src="docs/assets/logos/debian.svg" alt="Debian" width="28" height="28"></a>&nbsp;Debian</td>
      <td align="center">10 ~ 13</td>
    </tr>
    <tr>
      <td><a href="https://ubuntu.com"><img align="absmiddle" src="docs/assets/logos/ubuntu.svg" alt="Ubuntu" width="28" height="28"></a>&nbsp;Ubuntu</td>
      <td align="center">18.04 ~ 26.04 (LTS only)</td>
    </tr>
    <tr>
      <td><a href="https://fedoraproject.org"><img align="absmiddle" src="docs/assets/logos/fedora.svg" alt="Fedora" width="28" height="28"></a>&nbsp;Fedora</td>
      <td align="center">42 ~ 45</td>
    </tr>
    <tr>
      <td><a href="https://www.centos.org"><img align="absmiddle" src="docs/assets/logos/centos.svg" alt="CentOS Linux" width="28" height="28"></a>&nbsp;CentOS Linux</td>
      <td align="center">7 ~ 8</td>
    </tr>
    <tr>
      <td><a href="https://www.centos.org/centos-stream/"><img align="absmiddle" src="docs/assets/logos/centos-stream.svg" alt="CentOS Stream" width="28" height="28"></a>&nbsp;CentOS Stream</td>
      <td align="center">8 ~ 10</td>
    </tr>
    <tr>
      <td><a href="https://rockylinux.org"><img align="absmiddle" src="docs/assets/logos/rocky.svg" alt="Rocky Linux" width="28" height="28"></a>&nbsp;Rocky Linux</td>
      <td align="center">8 ~ 10</td>
    </tr>
    <tr>
      <td><a href="https://almalinux.org"><img align="absmiddle" src="docs/assets/logos/almalinux.svg" alt="AlmaLinux" width="28" height="28"></a>&nbsp;AlmaLinux</td>
      <td align="center">8 ~ 10</td>
    </tr>
    <tr>
      <td><a href="https://www.opensuse.org"><img align="absmiddle" src="docs/assets/logos/opensuse.svg" alt="openSUSE" width="28" height="28"></a>&nbsp;openSUSE</td>
      <td align="center">Leap 15.6 ~ 16.1 / Tumbleweed</td>
    </tr>
    <tr>
      <td><a href="https://archlinux.org"><img align="absmiddle" src="docs/assets/logos/arch.svg" alt="Arch Linux" width="28" height="28"></a>&nbsp;Arch Linux</td>
      <td align="center">rolling (x86_64)</td>
    </tr>
    <tr>
      <td><a href="https://www.alpinelinux.org"><img align="absmiddle" src="docs/assets/logos/alpine.svg" alt="Alpine Linux" width="28" height="28"></a>&nbsp;Alpine Linux</td>
      <td align="center">3.20 ~ 3.24</td>
    </tr>
  </table>
</div>

End-of-life releases in these ranges are included. Derivative distributions and releases that are not listed are not supported; see the [support matrix](docs/distro-support.md).

## Quick start

Run the script straight from GitHub to open its full-screen menu:

```bash
curl -fsSL https://github.com/hmes98318/mirrorctl/releases/latest/download/mirrorctl.sh | sudo bash
```

It needs Bash 4.2 or later; on Alpine Linux, install it first with `apk add bash`.

## Usage

To run single commands, download the script first:

```bash
curl -fsSLO https://github.com/hmes98318/mirrorctl/releases/latest/download/mirrorctl.sh
```

```bash
# Let mirrorctl pick the nearby mirror that answers fastest and works
sudo bash mirrorctl.sh apply --mirror auto

# Or list the mirrors near you, with their response time and bandwidth
bash mirrorctl.sh list

# And switch to a mirror from that list, by its ID
sudo bash mirrorctl.sh apply --mirror twds

# Switch back to the official sources
sudo bash mirrorctl.sh apply --mirror official

# Undo the latest change
sudo bash mirrorctl.sh restore
```

`apply` and `restore` show what will change, and ask before they write. The [usage guide](docs/usage.md) covers every command and option, and how to use mirrorctl in scripts.

## Documentation

The guides are written in Traditional Chinese.

- [Usage guide](docs/usage.md): requirements, commands, options, and automation
- [Support matrix](docs/distro-support.md): releases and the files that mirrorctl manages

## Contributing

Developers and contributors should start with the [development guide](docs/development.md), which covers setting up, building, testing in containers, and releasing.

The [architecture document](docs/architecture.md) explains the design.

## License

[MIT](LICENSE)
