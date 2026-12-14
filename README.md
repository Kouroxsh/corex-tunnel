<div align="center">

<pre>
┏━┓╺┳╸╻ ╻┏┓╻┏┓╻┏━╸╻
┣┳┛ ┃ ┃ ┃┃┗┫┃┗┫┣╸ ┃
╹┗╸ ╹ ┗━┛╹ ╹╹ ╹┗━╸┗━╸
</pre>

### تونل معکوس پرسرعت ایران ⇠ خارج، با یک دستور

**Fast Iran ⇠ Kharej reverse tunnel on Xray. One command, no domain, no CDN.**

[![Xray](https://img.shields.io/badge/Xray--core-26.x-blue?style=flat-square)](https://github.com/XTLS/Xray-core)
[![Bash](https://img.shields.io/badge/bash-script-4EAA25?style=flat-square&logo=gnubash&logoColor=white)](rtunnel.sh)
[![License: MIT](https://img.shields.io/badge/license-MIT-yellow?style=flat-square)](LICENSE)
[![Ubuntu | Debian](https://img.shields.io/badge/Ubuntu%20%7C%20Debian-supported-E95420?style=flat-square&logo=ubuntu&logoColor=white)](#)

[نصب در ۳ قدم](#-نصب-در-۳-قدم) · [چرا معکوس؟](#-چرا-تونل-معکوس) · [حالت پنل](#-حالت-پنل) · [عیب‌یابی](#-عیب‌یابی) · [English](#-english)

</div>

<div dir="rtl">

## ✨ چرا rtunnel؟

- ⚡️ **پرسرعت:** مسیر مستقیم بین دو سرور، بدون CDN و بدون واسطه.
- 🪄 **فوق‌العاده ساده:** یک دستور، یک منو، فقط Enter. توکن را از سرور ایران کپی می‌کنید و روی سرور خارج paste می‌کنید.
- 📱 **لینک و QR آماده:** آخر نصب، لینک `vless://` و QR code برای اسکن با گوشی چاپ می‌شود.
- 🔐 **رمزنگاری قوی:** VLESS با رمزنگاری `mlkem768x25519plus`. کلیدها فقط روی سرورهای خودتان ساخته می‌شوند.
- ♻️ **خودترمیم:** اگر هر کدام از سرورها ری‌استارت شود، تونل خودش دوباره وصل می‌شود.
- 🧩 **با پنل هم کار می‌کند:** Marzban و Marzneshin را خودکار تنظیم می‌کند. برای PasarGuard و 3x-ui / x-ui قدم‌به‌قدم راهنمایی می‌کند.
- 🚀 **تنظیمات شبکه:** BBR و بافرهای بزرگ‌تر TCP روی هر دو سرور.

## 🚀 نصب در ۳ قدم

**قدم ۱ — روی سرور ایران:**

</div>

```bash
bash <(curl -Ls https://raw.githubusercontent.com/kouroxsh/xray-reverse-tunnel/main/rtunnel.sh)
```

<div dir="rtl">

در منو `1` را بزنید، بعد برای بقیهٔ سؤال‌ها فقط Enter بزنید. آخر کار دو چیز چاپ می‌شود:
- یک **دستور آماده با توکن** برای سرور خارج
- **لینک کاربر** و QR code آن

**قدم ۲ — روی سرور خارج** دستوری را که سرور ایران چاپ کرد کپی کنید و بزنید. یا همان دستور قدم ۱ را بزنید، `2` را انتخاب کنید و توکن را paste کنید.

**قدم ۳ —** لینک یا QR را در اپ وارد کنید: v2rayNG، v2rayN، Hiddify یا Streisand. تمام! 🎉

بعد از نصب، دستور `rtunnel` روی هر دو سرور در دسترس است و همین منو را باز می‌کند.

### نمای ترمینال

</div>

```text
    ┏━┓╺┳╸╻ ╻┏┓╻┏┓╻┏━╸╻
    ┣┳┛ ┃ ┃ ┃┃┗┫┃┗┫┣╸ ┃
    ╹┗╸ ╹ ┗━┛╹ ╹╹ ╹┗━╸┗━╸
    Xray reverse tunnel · Iran ⇠ Kharej · v1.2.0
  ──────────────────────────────────────────────────────────
    This server: not set up

    1) Set up IRAN server    (entry · run this first)
    2) Set up KHAREJ server  (exit · paste the token)
    3) Status
    4) Show token / client link
    5) Uninstall
    0) Exit

  ? Choose [1]

  Setting up the IRAN server (standalone)
  ──────────────────────────────────────────────────────────
  ✔ Installing dependencies
  ✔ Xray 26.11.9 ready
  ✔ Public IP 203.0.113.10
  ✔ Generated fresh keys (VLESS + ML-KEM/X25519 encryption)
  ✔ Xray configured and running
  ✔ Network tuned (BBR + larger TCP buffers)
  ──────────────────────────────────────────────────────────
  ✔ IRAN server is ready  tunnel port 8443  ·  user port 2083
  ──────────────────────────────────────────────────────────

  STEP 2 ➜ run this on your KHAREJ server:

  bash <(curl -Ls …/rtunnel.sh) kharej --token 'rt1:…'

  CLIENT LINK (v2rayNG · v2rayN · Hiddify · Streisand)

  vless://…
  ▄▄▄▄▄▄▄ ▄ ▄▄ ▄▄▄▄▄▄▄
  █ ▄▄▄ █ ▀█▀▄ █ ▄▄▄ █   ← QR code
```

<div dir="rtl">

## 🤔 چرا تونل معکوس؟

روی خیلی از دیتاسنترهای ایران، اتصالی که **از ایران به خارج** شروع شود، بعد از چند بسته بسته یا خیلی کند می‌شود، مخصوصاً آپلود. ولی اتصالی که **از خارج به ایران** شروع شود معمولاً با سرعت کامل باز است.

rtunnel جهت را برعکس می‌کند: **سرور خارج خودش به سرور ایران زنگ می‌زند** و خط را باز نگه می‌دارد. ترافیک کاربرها از داخل همین خط رد می‌شود.

</div>

```
  📱 کاربر ──► 🇮🇷 سرور ایران :2083
                    ▲
                    │  تونل :8443  (اتصال را سرور خارج شروع می‌کند)
                    │
               🌍 سرور خارج ──► اینترنت
```

<div dir="rtl">

> **قبل از نصب** می‌توانید چک کنید روی مسیر شما کار می‌کند یا نه. بخش [تست مسیر](#-تست-مسیر) را ببینید.

## 📋 پیش‌نیازها

- دو سرور لینوکس با دسترسی root و systemd: یکی **ایران** و یکی **خارج**. Ubuntu و Debian تست شده‌اند و dnf/yum هم پشتیبانی می‌شود.
- اسکریپت آخرین نسخهٔ **Xray** را خودش نصب می‌کند. Xray باید جدید باشد (با **26.11.9** تست شده)، چون از قابلیت‌های جدید تونل معکوس VLESS استفاده می‌کند.
- اگر پورت‌های پیش‌فرض (`8443` و `2083`) پر باشند، اسکریپت خودش پورت آزاد بعدی را انتخاب می‌کند.

## 🧩 حالت پنل

اگر روی سرور ایران پنل دارید، در منو گزینهٔ **Panel** را بزنید. اسکریپت پنل را خودش پیدا می‌کند و بعد از آن همهٔ inboundهای کاربرها از تونل بیرون می‌روند. کاربرها را مثل قبل از خود پنل مدیریت می‌کنید.

| پنل | کار اسکریپت |
|---|---|
| **Marzban** | ✅ **کاملاً خودکار.** inbound تونل و قانون مسیریابی را به `xray_config.json` اضافه می‌کند، تونل را از لیست کاربرها پنهان می‌کند (`XRAY_EXCLUDE_INBOUND_TAGS`) و پنل را ری‌استارت می‌کند. |
| **Marzneshin** | ✅ **کاملاً خودکار.** همین کارها را روی کانفیگ marznode انجام می‌دهد. |
| **PasarGuard** | 🧭 **راهنما.** کانفیگ Core داخل دیتابیس پنل است، پس اسکریپت تکه‌های آمادهٔ JSON را چاپ می‌کند تا در **Settings ← Cores** اضافه کنید. |
| **3x-ui / x-ui** | 🧭 **راهنما.** تکه‌های JSON را برای **Xray Configs ← Advanced Template** چاپ می‌کند. |

**نسخهٔ Xray:** تونل به Xray نسخهٔ `25.10.15` یا جدیدتر نیاز دارد. Marzban و Marzneshin به‌طور پیش‌فرض Xray قدیمی‌تری دارند (`24.12` و `25.2`). اسکریپت خودش Xray جدید را کنار دادهٔ پنل می‌گذارد و پنل را به آن وصل می‌کند، همان کاری که `marzban core-update` می‌کند. Xray قدیمی دست نمی‌خورد.

**ایمنی:**
- قبل از هر تغییر، نسخهٔ پشتیبان در `/etc/rtunnel/` ذخیره می‌شود.
- کانفیگ جدید اول با Xray خود پنل تست می‌شود.
- اگر پنل بعد از ری‌استارت پورت تونل را باز نکند، همه‌چیز خودکار به حالت قبل برمی‌گردد.

**نکته‌ها:**
- اگر بعداً inbound جدیدی در پنل ساختید، `rtunnel panel-sync` را بزنید تا آن هم از تونل رد شود.
- در Marzneshin، inbound `rtunnel-in` را به هیچ سرویسی اضافه نکنید.
- **نودها:** Marzban و PasarGuard کانفیگ را به همهٔ نودها هم می‌فرستند. کاربرانی که به نود وصل می‌شوند، تونل جداگانهٔ خودشان را لازم دارند.
- `rtunnel uninstall` فقط چیزهایی را که خودش اضافه کرده پاک می‌کند و پنل را ری‌استارت می‌کند.

## ⌨️ استفادهٔ پیشرفته (بدون منو)

</div>

```bash
rtunnel iran                                  # Iran: standalone, defaults
rtunnel iran --mode panel                     # Iran: your panel (auto-detected)
rtunnel iran --panel marzban                  # Iran: pick the panel yourself
rtunnel panel-sync                            # Iran: after adding inbounds in the panel
rtunnel iran --transport xhttp --user-port 443
rtunnel kharej --token 'rt1:...'              # Kharej
rtunnel status | token | link | uninstall [--purge]
```

<div dir="rtl">

| گزینه | توضیح | پیش‌فرض |
|---|---|---|
| `--mode` | `standalone` یا `panel` | `standalone` |
| `--panel` | `marzban`، `marzneshin`، `pasarguard` یا `xui` | تشخیص خودکار |
| `--tunnel-port` | پورت تونل روی سرور ایران | `8443` |
| `--user-port` | پورت کاربرها (حالت مستقل) | `2083` |
| `--transport` | `ws`، `xhttp` یا `tcp` | `ws` |
| `--public-ip` | آی‌پی سرور ایران | خودکار |
| `--no-tune` | بدون تنظیمات BBR/TCP | — |
| `--xray-zip` | نصب Xray از فایل zip، وقتی GitHub روی سرور بسته است (برای Xray جدید پنل هم) | — |
| `--dry-run DIR` | فقط ساخت کانفیگ در یک پوشه، بدون تغییر در سیستم | — |

## 🧪 تست مسیر

قبل از نصب، با `iperf3` چک کنید که اتصال **از خارج به ایران** باز است:

</div>

```bash
# on the Iran server
iperf3 -s -p 5201 -1
# on the Kharej server: download to Iran, then upload from Iran (-R)
iperf3 -c <IRAN-IP> -p 5201 -t 5
iperf3 -c <IRAN-IP> -p 5201 -t 5 -R
```

<div dir="rtl">

اگر هر دو جهت سرعت خوبی داشت، rtunnel روی مسیر شما کار می‌کند. حجم این تست هم در سهمیهٔ ترافیک سرور حساب می‌شود.

## 🛠 عیب‌یابی

| مشکل | راه‌حل |
|---|---|
| `Kharej is NOT connected` | پورت تونل روی سرور ایران باز باشد، در فایروال دیتاسنتر هم. لاگ خارج را ببینید: `journalctl -u xray -n 50` |
| GitHub روی سرور ایران باز نمی‌شود | اسکریپت خودش راهنمایی می‌کند: فایل `Xray-linux-64.zip` را از [Releases](https://github.com/XTLS/Xray-core/releases) جای دیگری بگیرید و با `--xray-zip` بدهید |
| `generated Xray config is invalid` | Xray قدیمی است. `rtunnel uninstall --purge` را بزنید و دوباره نصب کنید |
| اپ کاربر وصل نمی‌شود | اپ را به‌روز کنید (پشتیبانی از VLESS encryption لازم است) یا `--transport tcp` را امتحان کنید |
| لاگ خارج: `blocked by a finalrule` | کانفیگ دستی عوض شده است. خروجی `freedom` باید `{"action":"allow"}` در `finalRules` داشته باشد |

لاگ کامل نصب: `/var/log/rtunnel.log`

## 🔐 امنیت

- توکن و فایل `/etc/rtunnel/rtunnel.env` حاوی کلیدها هستند. آن‌ها را جایی منتشر نکنید.
- همهٔ کلیدها روی سرور خودتان با `xray uuid` و `xray vlessenc` ساخته می‌شوند. چیزی به سرور ثالثی فرستاده نمی‌شود.
- خروجی سرور خارج دسترسی به آی‌پی‌های خصوصی و داخلی را می‌بندد.
- قبل از اجرای هر اسکریپتی با root، کدش را بخوانید، از جمله همین اسکریپت.

## ⚠️ محدودیت‌ها

- در **قطعی کامل اینترنت**، که هیچ بسته‌ای از کشور خارج نمی‌شود، هیچ تونلی کار نمی‌کند.
- اگر فیلترینگ اتصال‌های خارج‌به‌ایران را هم ببندد، این روش از کار می‌افتد.
- همهٔ کاربرها از یک اتصال TCP بین دو سرور رد می‌شوند (mux). در مسیرهای پر از packet loss ممکن است کند شود.

</div>

---

## 🇬🇧 English

**rtunnel** sets up an [Xray](https://github.com/XTLS/Xray-core) VLESS **reverse tunnel**. The foreign ("Kharej") server dials **into** the Iran server and keeps that connection open. User traffic arriving at the Iran server is carried back through it and exits abroad. On many Iranian networks, connections started from Iran to foreign IPs get cut or throttled, while connections started from abroad stay fast. rtunnel uses that asymmetry.

**Install:** run this on the Iran server, pick `1`, and press Enter through the prompts:

```bash
bash <(curl -Ls https://raw.githubusercontent.com/kouroxsh/xray-reverse-tunnel/main/rtunnel.sh)
```

Then run the command it prints on the Kharej server, or open the same menu there, pick `2`, and paste the token. Import the printed `vless://` link, or scan the QR code, in v2rayNG, v2rayN, Hiddify or Streisand.

- No domain, CDN or TLS certificate needed. The tunnel uses VLESS encryption (`mlkem768x25519plus`), with keys generated on your own servers.
- Standalone mode, or **panel mode**:
  - **Marzban** and **Marzneshin** are set up automatically. The script adds the tunnel inbound and routing rule, hides the inbound from user management, updates the panel's bundled Xray when it is too old, and restarts the panel.
  - Every change is backed up and tested with the panel's own Xray. If the tunnel port does not come up, everything is rolled back.
  - **PasarGuard** and **3x-ui / x-ui** get ready-to-paste JSON.
  - Run `rtunnel panel-sync` after adding inbounds.
- Picks free ports automatically, tunes BBR and TCP buffers, reconnects on its own after a reboot.
- After install, run `rtunnel` for the menu, or `rtunnel status | token | link | uninstall`.
- Tested with Xray 26.11.9. Needs a recent Xray with VLESS reverse and freedom `finalRules`.

## License

[MIT](LICENSE)
