# ZTE G7615+G7615V2 honk+doona ImageBuilder CI

fxfall/ZWRT 钉提交 `8c7d5d7d8e35ba95b1d488324064ae93f624ff80`（next 已删、
master 双机拆 subtarget，单 IB 装不下）+ daeuniverse/openwrt-packages 包定义
钉 `dc6714316c6a56522da8395e6c18e6122541954e` + daeuniverse/honk
`v0.1.0-beta.8`（doona 由 native-ui 内嵌，无独立 doona 包）。

## 用法
1. 手动跑 `build-imagebuilder`（默认输入）：一次全编产 standalone
   ImageBuilder 并发 release（`imagebuilder-<source_sha>`）。
2. 手动跑 `package-image`（默认输入）：从 IB release 组装双机固件，
   artifact `zte-g7615-g7615v2-honk-imagebuilder`。

双机同 subtarget `zte/zx279133`：G7615 认 `zx279132` 前缀、G7615V2 认
`zx279133` 前缀，**不能混刷**；G7615 没 Syzygy U-Boot 不要直接 sysupgrade。
含 PON 套件（zte-pon-tools/luci-app-zte-pon，V2 另 FTTR）、dnsmasq-full、
honk 0.1.0_beta8/honk-geodata/luci-app-honk；不含 daed/dae。
honk 默认禁用，LuCI 服务→Honk 启用；doona 面板不要暴露 WAN；
flow offload 首启默认关。
