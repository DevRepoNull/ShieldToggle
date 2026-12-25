<div align="center">
  <img src="../assets/logo.svg" alt="ShieldToggle Logo" width="540" />
  <p>
    <a href="../README.md">English</a> · <strong>فارسی</strong>
  </p>
  <p>
    <img src="https://img.shields.io/badge/PowerShell-5.1%2B-2563EB?style=flat-square&logo=powershell&logoColor=white" alt="PowerShell 5.1+" />
    <img src="https://img.shields.io/badge/Windows-10%20%7C%2011-0F172A?style=flat-square&logo=windows&logoColor=white" alt="Windows 10 and 11" />
    <img src="https://img.shields.io/badge/Dry%20Run--WhatIf-22C55E?style=flat-square" alt="Supports WhatIf" />
    <img src="https://img.shields.io/badge/License-MIT-64748B?style=flat-square" alt="MIT License" />
  </p>
</div>

<div dir="rtl">

---

به‌جای اینکه برای خاموش و روشن کردن Windows Defender بری سراغ فایل‌های `.exe` مشکوک و ناشناس توی اینترنت، **ShieldToggle** یه اسکریپت تمیز و خوانای PowerShell (همراه با دو تا میان‌بر کوچیک) هست که دقیقاً می‌دونی چه کاری انجام می‌ده، از تنظیمات قبلی سیستم بکاپ می‌گیره، کار Safe Mode رو درست هندل می‌کنه و آخر سر هم همه‌چیز رو سر جای اولش برمی‌گردونه.

## قبل از اینکه دست به چیزی بزنی

> [!IMPORTANT]
> **اول Tamper Protection رو خاموش کن.**
> برو به مسیر زیر و خاموشش کن:
> `Windows Security → Virus & threat protection → Manage settings → Tamper Protection`
> اگه این روشن باشه، ویندوز خیلی خونسرد تغییرات رو رد می‌کنه یا بعد از ریستارت برمی‌گردونه.

> [!WARNING]
> **حواست به BitLocker و پسورد Safe Mode باشه.**
> - اگر **BitLocker** فعاله، حتماً قبل از رفتن به Safe Mode **کلید بازیابی (Recovery Key)** رو دم دست داشته باش.
> - توی Safe Mode معمولاً **پسورد اکانت ویندوز** لازمه، نه PIN.

## چرا این از اسکریپت‌های معمولی بهتره؟

خیلی از اسکریپت‌های پراکنده همه‌چیز رو با پتک خاموش می‌کنن و موقع برگشت هم کل شاخه رجیستری رو پاک می‌کنن. اینجا سعی شده همه‌چیز آبرومند و تمیز باشه:

- **گزارش وضعیت بدون تغییر (`Status`):** وضعیت ادمین، Safe Mode، Tamper Protection، BitLocker، نه سرویس دیفندر، policyهای فعال و آیکون کنار ساعت رو نشون می‌ده، بدون اینکه به چیزی دست بزنه.
- **حالت تست (`-WhatIf`):** قبل از اجرای واقعی می‌تونی ببینی دقیقاً قراره چه اتفاقی بیفته.
- **بکاپ قبل از دستکاری:** مقدار اصلی `Start` سرویس‌ها رو توی `defender-service-backup.json` ذخیره می‌کنه و روی بکاپ قبلی بازنویسی نمی‌کنه.
- **مدیریت درست Safe Mode:** قبل از ریستارت، خروجی `bcdedit` رو چک می‌کنه که وسط بوت گیر نیفتی.
- **فقط خرابکاری خودش رو جمع می‌کنه:** موقع فعال‌سازی مجدد، فقط ۱۱ تا policyای که خودش ست کرده رو پاک می‌کنه و به تنظیمات قبلی سیستم یا سازمان کاری نداره.
- **تمیزکاری آیکون کنار ساعت:** کلید استاندارد `HKLM` رو برمی‌گردونه و ورودی‌های تکراری قدیمی (`HKCU` یا Scheduled Task قدیمی) رو پاک می‌کنه.
- **لاگ متنی کامل:** همه‌چیز توی `defender-toggle.log` ثبت می‌شه.

## شروع سریع

توی پوشه `ShieldToggle` یه پنجره PowerShell باز کن:

### ۱. دیدن وضعیت فعلی (بدون هیچ تغییری)

</div>

<div dir="ltr">

```powershell
powershell -ExecutionPolicy Bypass -File ".\Manage-Defender.ps1" -Action Status
```

</div>

<div dir="rtl">

### ۲. تست بدون اعمال تغییر (Dry Run)

</div>

<div dir="ltr">

```powershell
powershell -ExecutionPolicy Bypass -File ".\Manage-Defender.ps1" -Action Disable -WhatIf
powershell -ExecutionPolicy Bypass -File ".\Manage-Defender.ps1" -Action Enable -WhatIf
```

</div>

<div dir="rtl">

### ۳. غیرفعال‌سازی Windows Defender

</div>

<div dir="ltr">

```powershell
powershell -ExecutionPolicy Bypass -File ".\Manage-Defender.ps1" -Action Disable
# یا اجرای مستقیم میان‌بر:
powershell -ExecutionPolicy Bypass -File ".\Disable-Defender.ps1"
```

</div>

<div dir="rtl">

این کار در دو مرحله کوتاه انجام می‌شه:
1. **حالت عادی (Normal Mode):** تسک‌های زمان‌بندی‌شده دیفندر رو غیرفعال می‌کنه، اجرای خودکار آیکون کنار ساعت رو برمی‌داره، policyها رو ست می‌کنه، از مقدار اصلی سرویس‌ها بکاپ می‌گیره و برای رفتن به Safe Mode اجازه می‌گیره.
2. **حالت امن (Safe Mode):** مقدار `Start` سرویس‌های محافظت‌شده رو می‌ذاره روی `4` (Disabled)، فلگ Safe Mode رو حذف می‌کنه و سیستم رو به حالت عادی ریستارت می‌کنه.

### ۴. فعال‌سازی و بازیابی کامل

</div>

<div dir="ltr">

```powershell
powershell -ExecutionPolicy Bypass -File ".\Manage-Defender.ps1" -Action Enable
# یا اجرای مستقیم میان‌بر:
powershell -ExecutionPolicy Bypass -File ".\Enable-Defender.ps1"
```

</div>

<div dir="rtl">

موقع برگشت، policyهایی که خودش ساخته رو برمی‌داره، تسک‌ها رو دوباره فعال می‌کنه، اپ `Windows Security` رو در صورت نیاز دوباره ثبت می‌کنه، مقدار اصلی سرویس‌ها رو برمی‌گردونه (اگر هنوز `4` باشه از طریق Safe Mode) و آیکون کنار ساعت رو هم میاره بالا.

### سوییچ‌های کاربردی

| سوییچ | کارکرد |
| --- | --- |
| `-Action Status` | نمایش وضعیت فعلی بدون هیچ تغییری (پیش‌فرض). |
| `-Action Disable` | غیرفعال کردن دیفندر و آیکون کنار ساعت. |
| `-Action Enable` | برگرداندن policyها، تسک‌ها، سرویس‌ها و آیکون. |
| `-WhatIf` | فقط نشون می‌ده قراره چه کاری انجام بشه، بدون اجرای واقعی. |
| `-NoRebootPrompt` | سوال ریستارت خودکار رو رد می‌کنه (اگر دوست داری خودت دستی ریستارت کنی). |

هر دو فایل `Disable-Defender.ps1` و `Enable-Defender.ps1` خودشون درخواست دسترسی Administrator می‌دن و از `-NoRebootPrompt` و `-WhatIf` پشتیبانی می‌کنن.

## ساختار پوشه‌ها

</div>

<div dir="ltr">

```text
ShieldToggle/
├── assets/
│   └── logo.svg                 # لوگوی ساده و برداری
├── docs/
│   ├── README.fa.md             # همین راهنمای فارسی
│   └── GITHUB_SETUP.md          # توضیح ریپو، تگ‌ها/Topics و دستور Release
├── .gitignore                   # نادیده گرفتن لاگ و بکاپ محلی
├── LICENSE                      # لایسنس MIT
├── Manage-Defender.ps1          # اسکریپت اصلی (Status / Disable / Enable)
├── Disable-Defender.ps1         # میان‌بر غیرفعال‌سازی
├── Enable-Defender.ps1          # میان‌بر فعال‌سازی
└── README.md                    # راهنمای انگلیسی (صفحه اصلی ریپو)
```

</div>

<div dir="rtl">

## اگر به مشکل خوردی

<details>
<summary><strong>آیکون Windows Security کنار ساعت برنگشت.</strong></summary>

کلیدهای `Win + R` رو بزن و این مسیر رو اجرا کن:

<div dir="ltr">

```text
C:\Windows\System32\SecurityHealthSystray.exe
```

</div>

اگر سریع بسته شد، با `-Action Status` چک کن که `SecurityHealthService` هنوز روی `Start = 4` نمونده باشه و یه بار سیستم رو ریستارت کن.
</details>

<details>
<summary><strong>تغییرات بعد از ریستارت برگشت سر جای اولش.</strong></summary>

تقریباً همیشه مشکل از روشن بودن **Tamper Protection** هست. توی خروجی `-Action Status` خط `Tamper Protection` رو ببین.
</details>

<details>
<summary><strong>اگر فلگ Safe Mode گیر کرد و هر بار رفت توی Safe Mode چی؟</strong></summary>

توی Safe Mode یه PowerShell یا CMD با دسترسی ادمین باز کن و این دستور رو بزن:

<div dir="ltr">

```cmd
bcdedit /deletevalue {current} safeboot
```

</div>

بعد سیستم رو عادی ریستارت کن.
</details>

<details>
<summary><strong>توی Safe Mode کلیدهای <code>SecurityHealthService</code> و <code>wscsvc</code> چطور مدیریت می‌شن؟</strong></summary>

ویندوز این دو کلید رو تحت مالکیت <code>TrustedInstaller</code> قفل کرده. اگر تغییر عادی خطای Access Denied بده، ShieldToggle موقتاً مالکیت رو می‌گیره (با <code>SeTakeOwnershipPrivilege</code> / <code>SeRestorePrivilege</code>)، مقدار <code>Start</code> رو چه در حالت Disable و چه در حالت Enable عوض می‌کنه و داخل بلوک <code>finally</code> دقیقاً همون DACL و مالک اصلی رو برمی‌گردونه.
</details>

<details>
<summary><strong>فایل <code>defender-service-backup.json</code> پاک شده، مشکلی پیش میاد؟</strong></summary>

نه، اسکریپت خودش از مقادیر پیش‌فرض استاندارد ویندوز برای هر ۹ سرویس استفاده می‌کنه.
</details>

## سرویس‌هایی که مدیریت می‌کنه

</div>

<div dir="ltr">

`WinDefend`, `WdFilter`, `WdBoot`, `WdNisSvc`, `WdNisDrv`, `Sense`, `MDCoreSvc`, `SecurityHealthService`, `wscsvc`

</div>

<div dir="rtl">

## سلب مسئولیت

این ابزار برای سیستم‌های شخصی، تست و کارهای مدیریتی روی کامپیوترهایی ساخته شده که مال خودت هستن یا مدیریتشون دست توئه. کار کردن بدون آنتی‌ویروس ریسک داره؛ هر وقت کارت تموم شد دیفندر رو دوباره روشن کن (یا از یه آنتی‌ویروس مطمئن دیگه استفاده کن).

## لایسنس

تحت مجوز [MIT](../LICENSE) © 2026 [DevRepoNull](https://github.com/DevRepoNull) منتشر شده. اگر از این پروژه استفاده، فورک یا بازنشر می‌کنی، لطفاً نام سازنده اصلی و لینک ریپازیتوری رو نگه دار.

</div>
