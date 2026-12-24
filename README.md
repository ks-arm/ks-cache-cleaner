<div align="center">

<img src="icon-1024.png" width="128" alt="KS Cache Cleaner icon">

# KS Cache Cleaner

**แอป menu bar บน macOS ดูว่าแต่ละแอปกินพื้นที่ cache เท่าไหร่ แล้วกดเคลียร์ได้ในคลิกเดียว**

[![Release](https://img.shields.io/github/v/release/ks-arm/ks-cache-cleaner?label=release)](https://github.com/ks-arm/ks-cache-cleaner/releases/latest)
[![Build](https://img.shields.io/github/actions/workflow/status/ks-arm/ks-cache-cleaner/release.yml?label=build)](https://github.com/ks-arm/ks-cache-cleaner/actions/workflows/release.yml)
[![Downloads](https://img.shields.io/github/downloads/ks-arm/ks-cache-cleaner/total)](https://github.com/ks-arm/ks-cache-cleaner/releases)
![macOS 14+](https://img.shields.io/badge/macOS-14%2B-black?logo=apple)
[![License: MIT](https://img.shields.io/github/license/ks-arm/ks-cache-cleaner)](LICENSE)
![Apple Silicon | Intel](https://img.shields.io/badge/Apple%20Silicon%20%7C%20Intel-universal-blue)

[**ดาวน์โหลดเวอร์ชันล่าสุด**](https://github.com/ks-arm/ks-cache-cleaner/releases/latest)

<br><br>

<img src="docs/panel.png" width="400" valign="top" alt="Menu bar panel: disk usage and cache size per app, grouped by category">
&nbsp;
<img src="docs/settings.png" width="440" valign="top" alt="Settings window: Auto-clean schedule and what to clear">

<details>
<summary>โหมดสว่าง (Light mode)</summary>
<br>
<img src="docs/panel-light.png" width="400" valign="top" alt="Menu bar panel in light mode">
&nbsp;
<img src="docs/settings-light.png" width="440" valign="top" alt="Settings window in light mode">
</details>

</div>

---

## ✨ ฟีเจอร์

| | ฟีเจอร์ | รายละเอียด |
|---|---|---|
| 📊 | **% disk บน menu bar** | เห็นตลอดว่าใช้ไปเท่าไหร่ ขึ้น ⚠️ และแจ้งเตือนเมื่อใกล้เต็ม |
| 🗂️ | **แยกตามหมวด** | Browsers, Apps, Developer tools, Xcode & Simulator, Docker & Homebrew และอื่นๆ พร้อมไอคอนแอป |
| 📦 | **`node_modules` ของโปรเจกต์เก่า** | หาโปรเจกต์ที่ไม่ได้แตะนาน (ตั้งจำนวนวันได้) เปิด/ปิดการสแกนได้ |
| 🐳 | **Docker และ Homebrew** | ลบ image ที่ไม่ใช้, build cache, container ที่หยุดแล้ว และ `brew cleanup` |
| 🕰️ | **Time Machine local snapshots** | ดูจำนวน snapshot บนเครื่อง กด Delete เองเท่านั้น (ไม่อยู่ใน Clear all/ล้างอัตโนมัติ) ไม่แตะ backup บนดิสก์อื่น |
| ⏳ | **Temp folders** | เห็นโฟลเดอร์เกิน 100 MB ในโฟลเดอร์ temp ของผู้ใช้ (`$TMPDIR`) พร้อมเวลาแก้ไขล่าสุด ต้องกด Delete และยืนยันทีละรายการ ส่วน clone ชั่วคราวของ OpenCode เลือกลบเฉพาะตัวที่ไม่ได้แตะเกิน N วันได้ โดยเห็นชื่อทุกโฟลเดอร์ก่อนกด แม้ย้ายไปดิสก์อื่นผ่าน symlink |
| 🗑️ | **เทถังขยะ** | ผ่าน Finder ไม่ต้องให้สิทธิ์ Full Disk Access |
| ⏰ | **ล้างอัตโนมัติ** | ทุกวัน, ทุกสัปดาห์ หรือเมื่อ disk ใกล้เต็ม เลือกได้ว่าล้างอะไรบ้าง |
| 🕘 | **ประวัติ** | ดูว่าเคลียร์อะไรไป ได้พื้นที่คืนเท่าไหร่ |
| 🚀 | **เปิดตอน login** | เปิดให้เองตั้งแต่ครั้งแรก ปิดได้ใน Settings |
| 🔔 | **เช็กเวอร์ชันใหม่** | เช็กจาก GitHub Releases วันละครั้ง มีลิงก์ให้โหลดใน panel |

## 📥 ติดตั้ง

**ทางที่ 1: Homebrew**

```sh
brew install --cask ks-arm/tap/ks-cache-cleaner
```

อัปเดตด้วย `brew upgrade --cask ks-cache-cleaner` (ครั้งแรกที่เปิดต้องกด Open Anyway เหมือนกัน ดูด้านล่าง)

**ทางที่ 2: DMG**

1. โหลด `KS-Cache-Cleaner-<version>.dmg` จากหน้า [Releases](https://github.com/ks-arm/ks-cache-cleaner/releases/latest)
2. เปิด DMG แล้วลาก **KS Cache Cleaner** ไปไว้ใน **Applications**
3. เปิดแอป ไอคอนจะขึ้นที่ menu bar ด้านบนขวา

> [!IMPORTANT]
> แอปยังไม่ได้ notarize กับ Apple ครั้งแรกที่เปิดจะขึ้นว่า **"Not Opened"** ให้ทำอย่างใดอย่างหนึ่ง:
> - **System Settings → Privacy & Security** → เลื่อนลงแล้วกด **Open Anyway**
> - หรือรันใน Terminal:
>   ```sh
>   xattr -dr com.apple.quarantine "/Applications/KS Cache Cleaner.app"
>   ```

<details>
<summary>ตรวจว่าไฟล์ที่โหลดมาไม่เสีย</summary>

โหลดไฟล์ `.sha256` คู่กับ DMG มาไว้โฟลเดอร์เดียวกัน แล้วรัน:

```sh
shasum -a 256 -c KS-Cache-Cleaner-<version>.dmg.sha256
```

ต้องขึ้นว่า `OK`

</details>

## 🛡️ ลบอะไรบ้าง และไม่ลบอะไร

แอปลบเฉพาะไฟล์ที่สร้างใหม่ได้เอง แอปอาจเปิดช้าลงนิดหน่อยในครั้งแรกหลังเคลียร์

| | Clear all | กดลบทีละรายการ |
|---|:---:|:---:|
| Cache ของแอปและ browser | ✓ | ✓ |
| Cache ของ dev tools (npm, Gradle, pip, Xcode DerivedData ฯลฯ) | ✓ | ✓ |
| `brew cleanup` | ✓ | ✓ |
| ถังขยะ | — | ✓ |
| `node_modules` ของโปรเจกต์เก่า | — | ✓ |
| Docker image, build cache, container ที่หยุดแล้ว | — | ✓ |
| Xcode Archives | — | ✓ |
| Time Machine local snapshots (บนเครื่องนี้เท่านั้น) | — | ✓ |
| Temp folders (งานที่รันอยู่อาจใช้ไฟล์อยู่) | — | ✓ |
| Docker volume (อาจมีฐานข้อมูล) | — | — |
| แอปที่ชื่อตรงกับคำในช่อง **Locked** | — | — |

- **Clear all** และ **Temp folders** มีหน้ายืนยันก่อนลบ ปุ่มอื่นทำงานทันทีที่กด (ถังขยะ, `node_modules`, Xcode Archives, Time Machine snapshots และ Clear ของแต่ละแถวหรือกลุ่ม)
- Temp folders: ถ้า `opencode` เป็น symlink ไปดิสก์อื่น จะลบเฉพาะของข้างในปลายทาง ตัว symlink ยังอยู่ ส่วน symlink อื่นไม่แสดงและไม่ลบ
- ไม่ลบไฟล์ในดิสก์อื่น, disk image หรือ network share ที่ต่ออยู่ตรงโฟลเดอร์ cache/temp หรือข้างใน
- ล้างอัตโนมัติปิดไว้เป็นค่าเริ่มต้น
- ตั้งคำในช่อง Locked ได้ในหน้า Settings

## 🛠️ Build จาก source

ต้องมี Xcode Command Line Tools (`xcode-select --install`)

```sh
./build.sh   # build universal app ไปที่ ~/Applications แล้วเปิดแอป
./dmg.sh     # สร้าง dist/KS-Cache-Cleaner-<VERSION>.dmg พร้อม .sha256
./tests/run.sh   # รันเทสต์ทั้งหมดใน tests/
```

<details>
<summary>โครงสร้างโปรเจกต์</summary>

| ไฟล์ | หน้าที่ |
|---|---|
| `main.swift` | หน้าจอ menu bar และ Settings |
| `Scan.swift` | สแกนและลบ cache |
| `Prefs.swift` | ค่าตั้งค่า, เปิดตอน login, เช็กอัปเดต, ประวัติ |
| `build.sh` / `dmg.sh` | build แอปและ DMG |
| `.github/workflows/release.yml` | CI สำหรับ build และขึ้น Release |
| `VERSION` | เลขเวอร์ชัน |

- ค่าตั้งค่า: `defaults read local.cachecleaner`
- ประวัติ: `~/Library/Application Support/KS Cache Cleaner/history.json`

</details>

## 🚢 ออกเวอร์ชันใหม่

แก้เลขใน `VERSION` แล้ว push tag ที่ตรงกัน GitHub Actions จะเทสต์, build, ตรวจ binary และขึ้น Release ให้เอง

```sh
echo 1.3 > VERSION && git commit -am 'Release 1.3' && git tag v1.3 && git push && git push origin v1.3
```

```mermaid
flowchart LR
  A[push tag] --> B[เช็ก tag ตรงกับ VERSION] --> C[เทสต์] --> D[build universal] --> E[ตรวจ binary และลายเซ็น] --> F[สร้าง DMG] --> G[GitHub Release]
```

## 📄 License

[MIT](LICENSE) ใช้ แก้ไข และแจกจ่ายต่อได้ฟรี ทั้งงานส่วนตัวและงานเชิงพาณิชย์ ขอแค่คงข้อความลิขสิทธิ์ไว้
