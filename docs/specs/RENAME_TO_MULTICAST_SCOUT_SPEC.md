# Specification: Full Clean Rename — `IGMP-Tester` $\rightarrow$ `Multicast-Scout` (Option 2)

> **Prerequisite:** Rename the GitHub repository in GitHub Settings (`Settings -> General -> Repository name`) from `IGMP-Tester` to `Multicast-Scout`, and update the local git remote:
> ```bash
> git remote set-url origin git@github.com:Tom-McGuire/Multicast-Scout.git
> ```

---

## 1. Naming Mapping

| Item | Old Value | New Value |
| :--- | :--- | :--- |
| **Display Name** | `IGMP Tester` / `IGMP & Multicast Tester` | `Multicast Scout` |
| **Top Bar Title** | `IGMP TESTER` | `MULTICAST SCOUT` |
| **GitHub Repo** | `Tom-McGuire/IGMP-Tester` | `Tom-McGuire/Multicast-Scout` |
| **Dart Package (`pubspec.yaml`)** | `igmp_tester` | `multicast_scout` |
| **Executable / Binary Name** | `igmp_tester` | `multicast_scout` |
| **App / Bundle ID** | `...igmp_tester` | `com.tommcguire.multicast_scout` (match existing prefix) |
| **User Manual URL** | `.../IGMP-Tester/blob/main/USER_MANUAL.pdf` | `.../Multicast-Scout/blob/main/USER_MANUAL.pdf` |

---

## 2. Implementation Checklist

1. **Dart Package & Imports**:
   - Update `name: multicast_scout` in `pubspec.yaml` and update the description.
   - Replace all `package:igmp_tester/` imports across `lib/` and `test/` with `package:multicast_scout/`.
   - Run `flutter pub get`.
2. **UI Branding & Documentation**:
   - Update `MaterialApp.title`, Top Control Bar title/subtitle, Demo Walkthrough copy, Help/About dialogs, and `USER_MANUAL.pdf` URL (`https://github.com/Tom-McGuire/Multicast-Scout/blob/main/USER_MANUAL.pdf`).
   - Preserve wire-protocol identifiers like the `"IGMPTEST"` test packet magic header so existing Tx/Rx compatibility is never broken.
   - Update `README.md` and `USER_MANUAL.pdf` (if already generated).
3. **Desktop Platform Packaging**:
   - **Linux**: `linux/CMakeLists.txt` (`BINARY_NAME`, `APPLICATION_ID`), `linux/my_application.cc` (window title), and any `.desktop` packaging scripts.
   - **Windows**: `windows/CMakeLists.txt`, `windows/runner/main.cpp` (window title), `windows/runner/Runner.rc` (`FileDescription`, `ProductName`, `InternalName`, `OriginalFilename`), and `windows/installer/*.iss` (Inno Setup app name, output filename, executable name).
   - **macOS**: `macos/Runner/Configs/AppInfo.xcconfig` (`PRODUCT_NAME`, `PRODUCT_BUNDLE_IDENTIFIER`).
4. **CI / Release Workflows**:
   - Update `.github/workflows/release.yml` (and `ci.yml` if applicable) so built Windows/Linux/macOS zip, `.deb`, and Inno Setup installer filenames use `multicast_scout` / `Multicast-Scout`.
5. **Verification**:
   - Search codebase for remaining `igmp_tester` / `IGMP Tester` app-name strings.
   - Run `flutter analyze` and `flutter test` with zero errors.
