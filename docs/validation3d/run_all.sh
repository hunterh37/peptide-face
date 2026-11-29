#!/bin/zsh
# Renders all subjects through face3dlab (sequential, via buildq). Usage: run_all.sh [name ...]
cd "$(dirname $0)/../.."
BIN=tools/face3dlab/.build/release/face3dlab
OUT=docs/validation3d
PIDS=ghk-cu,matrixyl,argireline,bpc-157
typeset -A SEX AGE
SEX=(venezuelan female gambian female oldman male grayman male woman female man male)
AGE=(venezuelan 75 gambian 70 oldman 75 grayman 65 woman 28 man 40)
names=($@); (( $#names )) || names=(venezuelan gambian oldman grayman woman man)
for n in $names; do
  rm -f $OUT/${n}_3d_detect.json
  ~/.claude/scripts/buildq -- $BIN tools/facelab/photos/$n.jpg $OUT $n App/Resources/peptides.json $PIDS ${SEX[$n]} ${AGE[$n]} 2>&1 | tail -1
done
