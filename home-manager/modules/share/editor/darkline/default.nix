#
# Read and edit PDFs
# src: https://anoma.ly/darkline/
#

{ pkgs, ... }:
let
  inherit (pkgs.stdenv.hostPlatform) isDarwin;
  darklinePath = if isDarwin then
   "/Applications/Darkline.app/Contents/MacOS/Darkline" 
  else
    "darkline";
in {
  home.sessionVariables = {
    PDF_EDITOR = darklinePath;
  };
}
