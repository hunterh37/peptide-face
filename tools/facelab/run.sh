#!/bin/zsh
# run.sh <bin> <indir> <outdir> <peptide...>  renders all subjects for each peptide plus the bpc-157 control
BIN=$1 IN=$2 OUT=$3; shift 3
mkdir -p $OUT
for pid in bpc-157 "$@"; do for f in $IN/*.jpg; do n=$(basename $f .jpg)
  ~/.claude/scripts/buildq -- $BIN $f $OUT $n App/Resources/peptides.json $pid >/dev/null 2>&1
done; done
