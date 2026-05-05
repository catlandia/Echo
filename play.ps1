# Echo — open the project in Godot. Press F5 inside the editor to play.
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
& "$here\.tools\godot.exe" --path "$here\EchoGame"
