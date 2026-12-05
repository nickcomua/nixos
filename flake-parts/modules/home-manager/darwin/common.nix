# Darwin-specific home-manager config (extends shared)
{pkgs, ...}: {
  imports = [
    ../shared
  ];

  # Darwin-specific packages
  home.packages = with pkgs; [
    # macOS specific tools
    bruno
    xxh
    mkcert
    fnm
    tree-sitter
    openssl
    ffmpeg-full
  ];
}
