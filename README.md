# dotfiles

## macOS 環境を適用する

1. Nix をインストールする。

```sh
curl --proto '=https' --tlsv1.2 -sSf -L https://install.determinate.systems/nix | sh -s -- install
```

2. 新しいログインシェルを開く。

3. 初回のみ nix-darwin をインストールして構成を適用する。

```sh
sudo nix run github:nix-darwin/nix-darwin/nix-darwin-25.11#darwin-rebuild -- \
  switch --flake ~/dotfiles#VX-NT-0969
```

4. 2回目以降はインストール済みの `darwin-rebuild` を使う。

```sh
sudo darwin-rebuild switch --flake ~/dotfiles#VX-NT-0969
```

5. Node.js、Corepack、AWS CLI、SAM CLI の状態を確認する。

```sh
which node
node --version
corepack --version
pnpm --version
yarn --version
aws --version
sam --version
```

## unstable・master 由来の CLI を更新する

Homebrew から移した CLI は `nixpkgs-unstable` から、claude-code と codex は `nixpkgs-master` から取っている。launchd が毎朝 9:00 に `dotfiles-update-nixpkgs` を実行し、専用の worktree（`~/Library/Caches/dotfiles-update`）で両方の lock を進めてビルドする。ビルドが通ると `auto/update-nixpkgs` ブランチにコミットして通知する。パッケージ版の差分は `~/Library/Logs/dotfiles-update.log` に残るので、確かめてから適用する。

```sh
git merge --ff-only auto/update-nixpkgs
sudo darwin-rebuild switch --flake ~/dotfiles#VX-NT-0969
```

すぐに更新したいときは `launchctl kickstart gui/$(id -u)/org.nix-community.home.dotfiles-update-nixpkgs` で実行する。

ほかの input も進めるときは `.zshrc` の `darwin-update` を使う。引数は `nix flake update` に渡り、省略するとすべての input を進める。

```sh
darwin-update
sudo darwin-rebuild switch --flake ~/dotfiles#VX-NT-0969
```

## 運用方針

- Node.js 本体は Nix で管理する。
- `pnpm` と `yarn` は Corepack 経由で利用する。
- Node 製 CLI の追加は、まず Nix パッケージで供給できるかを確認する。
- Volta の `install` / `pin` は使わない。
- CLI は Nix で管理する。Homebrew は nixpkgs 版に問題があるもの（atlas・aws-sam-cli・terraform）と、自己更新する GUI アプリに限る。
- Rust の toolchain は rustup で管理する。
- Homebrew パッケージの自動更新と未宣言パッケージの削除は行わない。
