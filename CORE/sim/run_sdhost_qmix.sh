#!/bin/zsh
# Runs tb_sdhost_qmix.vhd (QNICE's block reads while the engine port has a read run open:
# M2M/vhdl/QNICE/sdhost.vhd against sd_card_model.vhd) with nvc, for the SPI and the native
# bus, runs parked after 0, 1 and 2 blocks, and a list of gaps between QNICE's reads.
# CORE/sim/run_sdhost_qmix.sh [gap ...]. Output in CORE/sim/build/sdhost_qmix/.
set -e
root=${0:A:h:h:h}
out=$root/CORE/sim/build/sdhost_qmix
mkdir -p $out
cd $out
nvc --std=2008 -a $root/M2M/vhdl/QNICE/sdhost.vhd $root/CORE/sim/sd_card_model.vhd $root/CORE/sim/tb_sdhost_qmix.vhd
gaps=(2 20 100 400 2000 20000)
(( $# )) && gaps=($@)
fails=0
for spi in true false; do for ahead in 0 1 2; do for gap in $gaps; do
  n="spi_${spi}_ahead${ahead}_gap${gap}"
  nvc --std=2008 -e tb_sdhost_qmix -gG_NAME=$n -gG_SPI_LOCKED=$spi -gG_AHEAD=$ahead -gG_GAP=$gap -gG_STREAM=${STREAM:-0} > /dev/null
  if nvc --std=2008 -r tb_sdhost_qmix --stop-time=4000ms > $n.log 2>&1 && grep -q "PASS: all checks" $n.log; then
    echo "PASS  $n"
  else
    echo "FAIL  $n"; grep -E "FAIL|rror" $n.log | sed 's/.*Error: //' | head -4
    fails=$((fails + 1))
  fi
done; done; done
echo "$fails failed"
