<p align="center">
  <img src="assets/icon/folio_icon.png" alt="Folio Logo" width="112" />
</p>

<h1 align="center">Folio</h1>

<p align="center">
  A simple, fast Android PDF e-reader built with Flutter.
</p>

> **Disclaimer:** This is a personal project created to learn Android app development and build a simple PDF e-reader tailored specifically to my own reading preferences.

---

## Features

### Library & File Discovery
- **Folder-Based Library (Android SAF)**: Pick a single root folder on your device and Folio recursively discovers all `.pdf` files inside it and its subfolders—without copying your PDFs into app storage or requiring broad "All Files Access" permission.
- **Swipeable Folder Tabs**: Swipe left/right across the library (or tap the filter chips) to move between **Recents**, **Root**, individual subfolders, and **All**. Opens on **Recents** by default.
- **Adaptive Bookshelf**: Toggle between **Grid** (3 columns on phones, 4 on tablets, 5–6 on larger screens) and **List** views, with cover thumbnails and reading progress indicators.
- **Search, Sort & Refresh**: Search by title, filename, or folder; sort by **Last read**, **Title (A–Z)**, **Date modified**, or **Reading progress**; pull down or use **Rescan folder** to detect added/removed PDFs; use **Clear recents** to reset recent history and reading progress.

### Reading Experience
- **Two Reading Layouts**: Switch between **Vertical continuous scroll** and **Horizontal page swipe**, both with smooth scrolling and pinch-to-zoom.
- **Instant Edge-Tap Navigation**: In page swipe mode, tap the left or right edge to turn pages with a smooth slide transition, or tap the center to toggle full-screen immersive mode.
- **Pinch-Out Page Preview Grid**: Pinch inward past original size to see the page smoothly shrink under your fingers—release early to spring back, or continue past the buffer to open an adaptive page preview grid for quick visual navigation.
- **Eye-Protection Reading Mode**: Toggle a warm yellow paper tint over pages for comfortable long reading sessions.
- **Bookmarks with Page Previews**: Bookmark pages per PDF and browse saved bookmarks in an adaptive preview grid with one-tap jump and removal.
- **Quick Page Jump & Scrubber**: Drag the bottom slider to preview a target page number (jumps on release), or tap the page indicator to enter a page number directly.
- **Reading Comfort**: Auto-resumes your last read page and zoom level per book, keeps the screen awake while reading, and follows your system Material 3 Light/Dark theme.

---

## Building & Running

### Prerequisites
- Flutter SDK (`>= 3.50`, Dart `>= 3.14`)
- Android SDK & NDK

### Commands
```bash
# Install dependencies
flutter pub get

# Static analysis
flutter analyze

# Run on a connected Android device or emulator
flutter run

# Build a release APK (arm64)
flutter build apk --release --target-platform android-arm64
```

The built release APK is output to `build/app/outputs/flutter-apk/app-release.apk`.
