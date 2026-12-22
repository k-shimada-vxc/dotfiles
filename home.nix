{
  lib,
  pkgs,
  pkgs-unstable,
  pkgs-master,
  username,
  homeDirectory,
  gh-stack,
  ...
}:

let
  nodejsPackage = pkgs.nodejs_24;

  artifactshareCli = pkgs.callPackage ./packages/artifactshare.nix { nodejs = nodejsPackage; };

  # skill は CLI と同じ derivation から取り、別に固定しない。CLI はコマンドのたびに
  # user scope の skill を自身の同梱版へ更新しようとし、版がずれると symlink の先の
  # store へ書き込みに行く（権限で失敗するだけだが、更新を促す案内が出続ける）。
  artifactshareSkill = "${artifactshareCli}/lib/node_modules/@artifactshare/cli/skills/artifactshare";

  managedAgentSkills = {
    "artifactshare" = artifactshareSkill;
    "code-drift-check" = ./agents/skills/code-drift-check;
    "design-doc" = ./agents/skills/design-doc;
    "explain-diff" = ./agents/skills/explain-diff;
    "gh-address-comments" = ./agents/skills/gh-address-comments;
    # `gh skill install` は preview で、入れた skill が Nix の管理外になるため、配布元の skill ディレクトリを直接 Nix 管理する。
    "gh-stack" = gh-stack + "/skills/gh-stack";
    "git-commit" = ./agents/skills/git-commit;
  };

  managedSkillLinks =
    root:
    lib.mapAttrs' (
      name: source: lib.nameValuePair "${root}/${name}" { inherit source; }
    ) managedAgentSkills;

  codexCli = pkgs.callPackage ./packages/codex.nix { inherit (pkgs-master) codex; };

  # ~/dotfiles の working tree は作業途中の変更を抱えていることがあるため、lock の更新は
  # 専用の worktree で行い、結果をブランチに積むだけにする。switch は sudo が要るので手で行う。
  updateNixpkgs = pkgs.writeShellApplication {
    name = "dotfiles-update-nixpkgs";
    runtimeInputs = [ pkgs.git ];
    text = ''
      repo="${homeDirectory}/dotfiles"
      worktree="${homeDirectory}/Library/Caches/dotfiles-update"
      branch="auto/update-nixpkgs"
      log="${homeDirectory}/Library/Logs/dotfiles-update.log"

      # nix.enable = false で Determinate Nix がデーモンを管理しているため、pkgs.nix ではなく
      # デーモンと版の揃ったインストール済みの nix を使う。
      export PATH="/nix/var/nix/profiles/default/bin:$PATH"

      exec >"$log" 2>&1
      trap 'osascript -e "display notification \"失敗しました: $log\" with title \"nixpkgs の更新\""' ERR

      if [ ! -e "$worktree/.git" ]; then
        git -C "$repo" worktree prune
        git -C "$repo" worktree add --detach "$worktree" main
      fi
      cd "$worktree"
      # 前回の失敗で残った変更や、未マージの前回分は捨てて main から作り直す。
      git checkout --force -B "$branch" main

      nix flake update nixpkgs-unstable nixpkgs-master
      if git diff --quiet flake.lock; then
        exit 0
      fi

      nix build .#darwinConfigurations.VX-NT-0969.system
      git commit -m "chore: nixpkgs-unstable と nixpkgs-master を更新" -- flake.lock
      nix store diff-closures /run/current-system ./result

      osascript -e "display notification \"$branch をマージして switch できます: $log\" with title \"nixpkgs の更新\""
    '';
  };
in
{
  home.username = username;
  home.homeDirectory = homeDirectory;
  home.stateVersion = "25.11";

  programs.home-manager.enable = true;

  home.file =
    # 自作 skill は skill ディレクトリ単位で Nix 管理し、各ツールの標準パスへ配る。
    (managedSkillLinks ".agents/skills")
    // (managedSkillLinks ".claude/skills")
    // {
      # エージェント横断の指示は dotfiles 側を正本にし、各ツールの標準パスへ配る。
      ".codex/AGENTS.md".source = ./agents/instructions/common.md;
      ".claude/CLAUDE.md".source = ./agents/instructions/common.md;
      ".claude/statusline-command.sh".source = ./agents/claude/statusline-command.sh;
      # /pstack:setup-pstack は ~/.claude/rules/ へ直接書き込むが、store への symlink になり
      # 書き込めなくなる。再実行で値を変えるときは、生成結果を dotfiles 側へ反映する。
      ".claude/rules/pstack-models.md".source = ./agents/claude/rules/pstack-models.md;

      # zsh プラグインは profile 直下ではなく固定のユーザー管理パスへ配置する。
      ".local/share/zsh/plugins/zsh-autosuggestions".source =
        "${pkgs.zsh-autosuggestions}/share/zsh-autosuggestions";
      ".local/share/zsh/plugins/fast-syntax-highlighting".source =
        "${pkgs.zsh-fast-syntax-highlighting}/share/zsh/plugins/fast-syntax-highlighting";
    };

  # ~/.claude.json の installMethod が native のため、native インストールの配置先である
  # ~/.local/bin/claude を Nix 管理の版へ向ける。管理外のものは上書きせずに止める。
  # 同じく ~/.claude.json の autoUpdates: false が前提で、自動更新が有効になると
  # ~/.local/share/claude/versions/ を指す symlink に張り替えられ、ここで止まる。
  home.activation.linkClaudeCode = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    claude_target="$HOME/.local/bin/claude"
    claude_managed="${pkgs-master.claude-code}/bin/claude"

    mkdir -p "$HOME/.local/bin"
    if [ -L "$claude_target" ]; then
      claude_current="$(readlink "$claude_target")"
      case "$claude_current" in
        /nix/store/*-claude-code-*/bin/claude)
          ln -sfn "$claude_managed" "$claude_target"
          ;;
        *)
          echo "Refusing to replace unmanaged claude symlink: $claude_current" >&2
          exit 1
          ;;
      esac
    elif [ -e "$claude_target" ]; then
      echo "Refusing to replace existing non-symlink claude: $claude_target" >&2
      exit 1
    else
      ln -s "$claude_managed" "$claude_target"
    fi
  '';

  # settings.json は Orca の hooks や /model などツール側も書き込むため、home.file で
  # 読み取り専用の symlink にはせず、dotfiles で決めたキーだけを既存の内容へ上書きマージする。
  # dotfiles から消したキーは前回の管理対象を記録しないと判別できないので、手で消す運用にする。
  home.activation.mergeClaudeSettings = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    claude_settings="$HOME/.claude/settings.json"
    claude_managed_settings="${./agents/claude/settings.json}"

    mkdir -p "$HOME/.claude"
    if [ -e "$claude_settings" ]; then
      ${pkgs.jq}/bin/jq -s '.[0] * .[1]' "$claude_settings" "$claude_managed_settings" > "$claude_settings.tmp"
      mv "$claude_settings.tmp" "$claude_settings"
    else
      cp "$claude_managed_settings" "$claude_settings"
      chmod u+w "$claude_settings"
    fi
  '';

  # スリープ中に過ぎた予定は復帰後に1回実行される。電源が切れていた日は飛ばす。
  launchd.agents.dotfiles-update-nixpkgs = {
    enable = true;
    config = {
      ProgramArguments = [ "${updateNixpkgs}/bin/dotfiles-update-nixpkgs" ];
      StartCalendarInterval = [
        {
          Hour = 9;
          Minute = 0;
        }
      ];
    };
  };

  # Node.js の実行基盤だけを固定し、pnpm / yarn は pkgs.corepack_24 の shim から Corepack に委ねる。
  # bun はランタイム兼パッケージマネージャーで Corepack の管理対象外なので、単独パッケージとして固定する。
  home.packages = [
    artifactshareCli
    codexCli
    nodejsPackage
    pkgs.bat
    pkgs.bun
    pkgs.corepack_24
    pkgs.eza
    pkgs.fzf
    pkgs.nixfmt
    pkgs.openapi-generator-cli
    pkgs.python3
    pkgs.ripgrep
    pkgs.starship
    # 更新の速いコーディングエージェントは unstable でも channel の前進待ちで遅れるため、master から取る。
    pkgs-master.claude-code
  ]
  # Homebrew から移した CLI。nixos-25.11 では移行前の brew 版より古くなるものがあるため、
  # 個別に系統を選び分けず unstable に揃える。
  ++ (with pkgs-unstable; [
    awscli2
    curl
    deno
    docutils
    duckdb
    gh
    # 既定の go は 1.26 で、移行前の brew 版 1.27 より古いため minor を明示する。
    go_1_27
    golangci-lint
    graphviz
    groff
    jq
    mosh
    pgcli
    pipx
    postgresql_16
    python3Packages.cfn-lint
    # brew の rust は toolchain を1版に固定するため、プロジェクトごとに toolchain を切り替えられる rustup にする。
    rustup
    shellcheck
    # 公式の pkg は /usr/local へ入れて Nix の管理外になるため、nixpkgs 版で入れる。
    ssm-session-manager-plugin
    tmux
    tree
    uv
    yq-go
  ]);
}
