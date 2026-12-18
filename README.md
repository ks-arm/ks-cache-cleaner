# KS Cache Cleaner

แอป menu bar บน macOS ดูว่าแต่ละแอปใช้ cache เท่าไหร่ แล้วกดเคลียร์ได้ทันที

- แสดง % disk ที่ใช้บน menu bar พร้อม ⚠️ เมื่อใกล้เต็ม
- แยก cache ตามหมวด: Browsers, Apps, Developer tools, Xcode & Simulator, Docker & Homebrew, ฯลฯ
- ลบ `node_modules` ของโปรเจกต์ที่ไม่ได้แตะนาน (ตั้งจำนวนวันได้)
- เคลียร์ Docker (image, build cache, container ที่หยุดแล้ว) และ `brew cleanup`
- เทถังขยะ
- ประวัติการเคลียร์ และล้างอัตโนมัติ (ทุกวัน / ทุกสัปดาห์ / เมื่อ disk ใกล้เต็ม)
- แจ้งเตือนเมื่อ disk ใกล้เต็ม
- เปิดอัตโนมัติตอน login (ปิดได้ใน Settings → General)
- เช็กเวอร์ชันใหม่จาก GitHub Releases วันละครั้ง
- เปิด/ปิดการสแกน `node_modules` ได้ (Settings → Old projects)

รองรับ Apple Silicon และ Intel, macOS 14 ขึ้นไป

## ติดตั้ง

1. โหลด `KS-Cache-Cleaner-<version>.dmg` จากหน้า [Releases](../../releases)
2. เปิด DMG แล้วลาก **KS Cache Cleaner** ไปไว้ใน Applications
3. แอปยังไม่ได้ notarize กับ Apple ครั้งแรกจะขึ้นว่า "Not Opened" ให้ทำอย่างใดอย่างหนึ่ง:
   - System Settings → Privacy & Security → กด **Open Anyway**
   - หรือรันใน Terminal:
     ```sh
     xattr -dr com.apple.quarantine "/Applications/KS Cache Cleaner.app"
     ```

ตรวจว่าไฟล์ไม่เสีย:

```sh
shasum -a 256 -c KS-Cache-Cleaner-1.1.dmg.sha256
```

## ความปลอดภัยของข้อมูล

- ทุกการลบต้องกดยืนยันใน panel ก่อน
- **Clear all** ไม่รวมถังขยะ, `node_modules`, Docker และ Xcode Archives
- Docker volume ถูกล็อก ไม่ลบให้
- แอปที่มีชื่อตรงกับคำในช่อง Locked (ตั้งได้ในหน้า Settings) จะไม่ถูกลบ
- ล้างอัตโนมัติปิดไว้เป็นค่าเริ่มต้น

## Build จาก source

ต้องมี Xcode Command Line Tools (`xcode-select --install`)

```sh
./build.sh   # build universal app ไปที่ ~/Applications, ตั้งเปิดตอน login, แล้วเปิดแอป
./dmg.sh     # สร้าง dist/KS-Cache-Cleaner-<VERSION>.dmg พร้อม .sha256
```

## ออกเวอร์ชันใหม่

แก้เลขใน `VERSION` แล้ว push tag ที่ตรงกัน GitHub Actions จะ build, ตรวจ และขึ้น Release ให้เอง

```sh
echo 1.3 > VERSION && git commit -am 'Release 1.3' && git tag v1.3 && git push && git push origin v1.3
```

เลขเวอร์ชันอยู่ในไฟล์ `VERSION`

| ไฟล์ | หน้าที่ |
|---|---|
| `Scan.swift` | สแกนและลบ cache |
| `Prefs.swift` | ค่าตั้งค่าและประวัติ |
| `main.swift` | หน้าจอ menu bar และ Settings |

ค่าตั้งค่าเก็บใน `defaults read local.cachecleaner` ประวัติเก็บที่ `~/Library/Application Support/KS Cache Cleaner/history.json`
