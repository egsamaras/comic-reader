#!/bin/zsh
# Launches the built app in the background with throwaway data, so testing never touches real progress.
# usage: launch-test.sh <data folder> [comic]
app="${0:A:h}/../build/Comic Reader.app"
open -g --env COMICREADER_DATA="$1" -a "${app:A}" ${2:+"${2:A}"}
