#!/usr/bin/env bash
# Prepare fxfall/ZWRT@8c7d5d7d tree for ZTE G7615+G7615V2 ImageBuilder
# production with daeuniverse honk v0.1.0-beta.8 (doona embedded).
# Env: OPENWRT_DIR HONK_SRC PKGS_DIR CONFIG_SEED OVERLAY_DIR META_DIR
#      DISABLE_FLOW_OFFLOAD
set -euo pipefail
: "${OPENWRT_DIR:?}" "${HONK_SRC:?}" "${PKGS_DIR:?}" "${CONFIG_SEED:?}" "${OVERLAY_DIR:?}"
META_DIR="${META_DIR:-$OPENWRT_DIR/../artifacts-meta}"; mkdir -p "$META_DIR"
export GIT_TERMINAL_PROMPT=0
cd "$OPENWRT_DIR"
for dev in zte_g7615 zte_g7615v2; do
  grep -Rqs "define Device/${dev}$" target/linux/zte/image/ || {
    echo "::error::Device/${dev} not found (wrong repo/branch?)"
    grep -rhoE 'define Device/[A-Za-z0-9_-]*g7615[A-Za-z0-9_-]*' target/linux/zte/image/ | sort -u || true
    exit 1; }
done
grep -q '^KERNEL_PATCHVER:=7.3$' target/linux/zte/Makefile || {
  echo "::error::KERNEL_PATCHVER != 7.3 (fxfall/ZWRT@next changed?)"
  grep KERNEL_PATCHVER target/linux/zte/Makefile || true; exit 1; }
# honk 源码与 daeuniverse 包定义必须齐全；native-ui 靠 ci/fetch-doona.sh
# 拉 pins.env 锁定的 doona 并嵌入，缺了就不是 honk+doona。
test -f "$HONK_SRC/Cargo.toml"
test -f "$HONK_SRC/ci/fetch-doona.sh"
test -f "$HONK_SRC/.github/ci/pins.env"
for name in honk honk-geodata luci-app-honk luci-lib-daeuniverse vmlinux-btf-builtin; do
  test -f "$PKGS_DIR/$name/Makefile"
done
# honk 0.1.0_beta8 依赖断言（包定义钉 dc67143，PT1570 版核查）
grep -q '+honk-geodata' "$PKGS_DIR/honk/Makefile"
grep -q '+kmod-nfnetlink-queue' "$PKGS_DIR/honk/Makefile"
grep -q '+v2ray-geoip +v2ray-geosite' "$PKGS_DIR/honk-geodata/Makefile"
grep -m1 '^version' "$HONK_SRC/Cargo.toml" || true
# PON 包定义必须存在（DEVICE_PACKAGES 引用，缺了 defconfig 会静默丢；
# luci-app-zte-pon/fttr 可能来自 fxfall luci feed，feeds install 后再查）
for p in zte-pon-tools zte-fttrd; do
  grep -Rqs "define Package/${p}$" package/ target/ 2>/dev/null || \
    echo "::warning::package def $p not found in tree (may come from feed)"
done
# IB standalone 会为 subtarget 全部 profile 生成 kernel FIT；star_sg659hz
# kernel slot 仅 0x600000（可用 5.5MiB），带 BTF 的 kernel 装不下，
# target/linux install 硬失败（ZTE IB run #1 实测）。只打包双机，
# 从 IB 树去掉这个 community profile（auto-include，删文件不影响 Config.in）。
rm -f target/linux/zte/image/boards/community/star_sg659hz.mk
test ! -e target/linux/zte/image/boards/community/star_sg659hz.mk
./scripts/feeds update -a
./scripts/feeds install -a
# Go 默认版本不切：honk 是 Rust，不需要 Go；fxfall feed 默认
# GO_DEFAULT_VERSION=1.26 只影响选中的 Go 包，本种子不选 xray/daed
# 等需 go>=1.27 的包（此前 daed 版切 1.27 是为其 go.mod，此处无此需求；
# 若将来加 Go 包，先查其 go.mod 再决定，PassWall2 教训）。
grep -E '^GO_DEFAULT_VERSION' feeds/packages/lang/golang/golang-values.mk || true
# feed 同名包遮蔽：删符号链接确保选注入版；daed/dae 也删防误选。
# v2ray-geoip/geosite 是 honk-geodata 依赖，保留 feed 链接。
for name in honk honk-geodata honk-geodata-none luci-app-honk luci-lib-daeuniverse vmlinux-btf vmlinux-btf-builtin daed luci-app-daed dae; do
  find package/feeds -maxdepth 2 -name "$name" -type l -delete 2>/dev/null || true
done
# --- Inject daeuniverse packages (5) + honk source ---
# vmlinux-btf-builtin 满足 honk 的 +vmlinux-btf 依赖；源码放
# package/daeuniverse/honk/src（包 Makefile 预期位置），doona 内嵌。
mkdir -p package/daeuniverse
for name in honk honk-geodata luci-app-honk luci-lib-daeuniverse vmlinux-btf-builtin; do
  rm -rf "package/daeuniverse/$name"
  cp -a "$PKGS_DIR/$name" "package/daeuniverse/$name"
done
mkdir -p package/daeuniverse/honk/src
rsync -a --exclude .git "$HONK_SRC/" package/daeuniverse/honk/src/
test -f package/daeuniverse/honk/src/Cargo.toml

# --- Kernel fragment: fxfall config-7.3 默认 DEBUG_INFO=y 但 BTF 未开 ---
# honk 是 CO-RE eBPF，没有 BTF 直接起不来。种子 CONFIG_KERNEL_* 与
# fragment 双写，kernel compile 后 verify-kernel.sh 查生成结果。
# NET_SCH_INGRESS/NET_CLS_BPF/VETH 必须保持 =m（honk check_kernel 只认
# .ko 模块文件，上游改 =y 时强制回 =m 后断言，不裸断言杀 rerun）。
set_kernel_symbol() {
  local file="$1" sym="$2" val="$3"
  if grep -qE "^(# )?${sym}(=| is not set)" "$file"; then
    if [ "$val" = "n" ]; then sed -i -E "s@^(# )?${sym}(=.*| is not set)@# ${sym} is not set@" "$file"
    else sed -i -E "s@^(# )?${sym}(=.*| is not set)@${sym}=${val}@" "$file"; fi
  elif [ "$val" = "n" ]; then echo "# ${sym} is not set" >> "$file"
  else echo "${sym}=${val}" >> "$file"; fi
}
shopt -s nullglob
kernel_configs=(target/linux/zte/config-* target/linux/zte/*/config-*)
[ "${#kernel_configs[@]}" -gt 0 ] || { echo "::error::no zte kernel config fragment found"; exit 1; }
for f in "${kernel_configs[@]}"; do
  [ -f "$f" ] || continue
  echo "kernel fragment: $f"
  for sym in CONFIG_BPF CONFIG_BPF_SYSCALL CONFIG_BPF_JIT CONFIG_CGROUP_BPF \
             CONFIG_CGROUPS CONFIG_XDP_SOCKETS CONFIG_NET_SCHED \
             CONFIG_NET_CLS_ACT CONFIG_NET_INGRESS CONFIG_NET_EGRESS \
             CONFIG_NET_NS CONFIG_BPF_EVENTS \
             CONFIG_DEBUG_INFO CONFIG_DEBUG_INFO_BTF \
             CONFIG_FUNCTION_TRACER CONFIG_DYNAMIC_FTRACE; do
    set_kernel_symbol "$f" "$sym" y
  done
  for sym in CONFIG_NET_SCH_INGRESS CONFIG_NET_CLS_BPF CONFIG_VETH; do
    set_kernel_symbol "$f" "$sym" m
  done
  set_kernel_symbol "$f" CONFIG_DEBUG_INFO_REDUCED n
done
grep -qsx 'CONFIG_DEBUG_INFO_BTF=y' "${kernel_configs[@]}" || {
  echo "::error::BTF fragment edit failed"; exit 1; }
grep -qsx 'CONFIG_NET_SCH_INGRESS=m' "${kernel_configs[@]}" || {
  echo "::error::NET_SCH_INGRESS=m fragment edit failed"; exit 1; }
# --- Files overlay: bpffs 开机挂载 + (可选) 关闭 flow offload ---
mkdir -p files; cp -a "$OVERLAY_DIR/." files/
chmod +x files/etc/init.d/bpffs 2>/dev/null || true
if [ "${DISABLE_FLOW_OFFLOAD:-true}" = "true" ]; then
  chmod +x files/etc/uci-defaults/99-honk-flow-offload 2>/dev/null || true
  echo "overlay: bpffs init + disable flow_offloading on first boot"
else
  rm -f files/etc/uci-defaults/99-honk-flow-offload
  echo "overlay: bpffs init only; flow offloading left at source default"
fi
# --- Config seed + defconfig + assertions ---
cp "$CONFIG_SEED" .config
make defconfig
fail=0
for sym in CONFIG_TARGET_zte CONFIG_TARGET_zte_zx279133 \
  CONFIG_TARGET_MULTI_PROFILE CONFIG_TARGET_PER_DEVICE_ROOTFS \
  CONFIG_TARGET_DEVICE_zte_zx279133_DEVICE_zte_g7615 \
  CONFIG_TARGET_DEVICE_zte_zx279133_DEVICE_zte_g7615v2 \
  CONFIG_IB CONFIG_IB_STANDALONE CONFIG_DEVEL CONFIG_CCACHE \
  CONFIG_PACKAGE_luci CONFIG_PACKAGE_honk CONFIG_PACKAGE_honk-geodata \
  CONFIG_PACKAGE_luci-app-honk CONFIG_PACKAGE_vmlinux-btf-builtin \
  CONFIG_KERNEL_DEBUG_INFO_BTF \
  CONFIG_KERNEL_XDP_SOCKETS \
  CONFIG_PACKAGE_dnsmasq-full CONFIG_PACKAGE_firewall4 CONFIG_PACKAGE_ip-full; do
  grep -qx "${sym}=y" .config || { echo "::error::${sym}=y dropped by defconfig"; grep -E "^#? ?${sym}(=| is not set)" .config || true; fail=1; }
done
# honk 依赖与 PON/FTTR 至少 =m 进 IB 包仓库供打包选入；
# DEVICE_PACKAGES 的 =m 包不在 generic manifest，defconfig 后就断言
for sym in CONFIG_PACKAGE_ca-bundle CONFIG_PACKAGE_v2ray-geoip \
  CONFIG_PACKAGE_v2ray-geosite CONFIG_PACKAGE_zoneinfo-asia \
  CONFIG_PACKAGE_luci-compat CONFIG_PACKAGE_kmod-sched-core \
  CONFIG_PACKAGE_kmod-sched-bpf CONFIG_PACKAGE_kmod-veth \
  CONFIG_PACKAGE_zte-pon-tools CONFIG_PACKAGE_luci-app-zte-pon \
  CONFIG_PACKAGE_zte-fttrd CONFIG_PACKAGE_luci-app-zte-fttr; do
  grep -qE "^${sym}=[ym]$" .config || { echo "::error::${sym} not selected (missing from IB repo)"; grep -E "^#? ?${sym}(=| is not set)" .config || true; fail=1; }
done
# 冲突对/不需要的核心：defconfig 不报错，rootfs 组装 apk 才失败
for sym in CONFIG_PACKAGE_dnsmasq CONFIG_PACKAGE_firewall CONFIG_PACKAGE_ip-tiny \
  CONFIG_PACKAGE_honk CONFIG_PACKAGE_luci-app-honk CONFIG_PACKAGE_dae \
  CONFIG_PACKAGE_mihomo CONFIG_PACKAGE_sing-box; do
  if grep -qx "${sym}=y" .config; then echo "::error::${sym}=y conflict/unwanted"; fail=1; fi
done
[ "$fail" -eq 0 ] || exit 1
./scripts/diffconfig.sh > "$META_DIR/diffconfig.txt" || true
cp .config "$META_DIR/defconfig.config"
echo "prepare OK: dual profile + IB + honk/luci-app-honk/vmlinux-btf-builtin + BTF"
