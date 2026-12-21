#Requires AutoHotkey v2.0
#SingleInstance Force

; 無変換キー（vk1D）を押している間だけ有効
#HotIf GetKeyState("vk1D", "P")
h::Left
j::Down
k::Up
l::Right
#HotIf

; Ctrl+Alt+R でこのスクリプトを読み込み直す。
; HJKL が効かなくなったとき（Windows がキーフックを外したとき）用。
; 修飾キーだけの組み合わせは RegisterHotKey で登録されるので、フックが外れても効く
^!r::Reload
