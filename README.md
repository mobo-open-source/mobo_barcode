# Mobo Barcode

![Flutter](https://img.shields.io/badge/Flutter-%2302569B.svg?style=for-the-badge&logo=Flutter&logoColor=white)
![Dart](https://img.shields.io/badge/Dart-0175C2?style=for-the-badge&logo=dart&logoColor=white)
![Android](https://img.shields.io/badge/Android-3DDC84?style=for-the-badge&logo=android&logoColor=white)
![iOS](https://img.shields.io/badge/iOS-000000?style=for-the-badge&logo=ios&logoColor=white)
![License](https://img.shields.io/badge/license-Apache%202.0-blue.svg?style=for-the-badge)


Mobo Barcode is a robust mobile solution designed to seamlessly integrate with Odoo, empowering businesses to manage their warehouse operations through fast and accurate barcode scanning. Built with Flutter, it offers a high-performance, intuitive interface for processing stock pickings, recording inventory counts, managing manufacturing orders, and tracking product stock — all in real time from your Android or iOS device.

##  Key Features

###  Barcode & QR Scanning
- **Live Camera Scanning**: Instant barcode and QR code recognition using the device camera.
- **Lots, Serials & Packages**: Lot numbers, serial numbers, packages, packagings and GS1 barcodes are read during transfers, counts and production.
- **Scan-to-Action Routing**: A single scan automatically routes to the correct workflow — product lookup, stock picking, or inventory count.
- **Audio & Haptic Feedback**: Audible beep and haptic vibration on every successful scan for hands-free, heads-up warehouse usage.
- **Flash Overlay**: Visual flash confirmation on each scan for high-ambient-light environments.
- **QR Code Display**: Generate and show QR codes for locations or products directly within the app.

###  Inventory Counting
- **Inventory Count Mode**: Scan products to record or update on-hand quantities against Odoo stock quants in real time.
- **Picking Mode**: Process receipts, deliveries, and internal transfers by scanning move lines directly.
- **RFID Batch Display**: Animated live counter for RFID tag batch-scan sessions.
- **Backorder Handling**: Prompt to create a backorder or mark the picking done when quantities are partially fulfilled.

###  Warehouse Operations
- **Operation Types**: Browse all configured picking types — receipts, deliveries, internal transfers, and manufacturing — filtered to the active company.
- **Stock Pickings List**: View, filter, group, and search pickings with server-side pagination for large datasets.
- **Picking Validation**: Validate pickings with optional backorder creation directly from the device.
- **PDF Reports**: Download and open picking or delivery PDF reports from within the app.
- **Scrap Recording**: Record scrap moves with product, quantity, source location, and destination location.
- **Cancel Operations**: Cancel pickings and manufacturing orders with confirmation safeguards.

###  Manufacturing Orders
- **Manufacturing Overview**: Distinct view for production orders grouped by status with advanced filtering.
- **Component Scanning**: Scan components to record consumption against manufacturing order move lines.
- **Production Output**: Record and confirm finished product quantities against the Bill of Materials.
- **Order Validation**: Mark manufacturing orders as produced and validate from the mobile interface.

###  Product & Stock Listing
- **Stock Quant Browser**: Browse on-hand stock quantities per location with search and filter.
- **Product Details**: View detailed product information including unit of measure, lot/serial tracking, and current stock levels.
- **Smart Filtering**: Advanced filtering options to quickly locate specific products or stock entries.

###  Security & User Experience
- **App Lock**: Fingerprint or Face ID when the app is opened and when it is returned to.
- **Certificate Check**: A server with an unknown certificate is only used after you have approved that certificate.
- **2-Factor Authentication (2FA)**: Full TOTP support for Odoo accounts with 2FA enabled.
- **Multi-Account Support**: Store and switch between multiple Odoo accounts and databases instantly.
- **Multi-Company Support**: Select and switch active company; all operations respect the active company context.
- **Session Management**: Secure session handling with automatic expiry detection and seamless re-login.
- **Offline Awareness**: Real-time connectivity banner with graceful degradation when the server is unreachable.
- **Dark Mode**: Fully optimised dark theme for comfortable usage in low-light warehouse environments.
- **Performance**: Optimised with server-side pagination and domain-based filtering for large datasets.

##  Screenshots


<div>
  <img src="assets/git/1.png" width="200" height="500" style="margin:8px;" />
  <img src="assets/git/2.png" width="200" height="500" style="margin:8px;" />
  <img src="assets/git/3.png" width="200" height="500" style="margin:8px;" />
  <img src="assets/git/4.png" width="200" height="500" style="margin:8px;" />
</div>


##  Technology Stack

Mobo Barcode is built using modern technologies to ensure reliability and performance:

- **Frontend**: Flutter (Dart)
- **State Management**: Provider
- **Backend Integration**: Odoo JSON-RPC (`odoo_rpc`)
- **Barcode Scanning**: `mobile_scanner`
- **Authentication**: Local Auth (Biometrics) & Odoo Session Management
- **Secure Storage**: `flutter_secure_storage` & `shared_preferences`
- **Connectivity**: `connectivity_plus`
- **UI / Icons**: Google Fonts, HugeIcons, Lottie, Shimmer
- **Audio Feedback**: `audioplayers`
- **Reporting**: PDF download & in-app file viewing (`open_file`)

##  Supported Odoo Versions

- **Odoo 16 to 20** (Enterprise, with the Barcode app installed)

##  Getting Started

### Prerequisites
- Flutter SDK (Latest Stable)
- An Odoo Enterprise server, version 16 to 20, with the Barcode app installed
- Android Studio or VS Code

### Installation

1. **Clone the repository**
   ```bash
   git clone https://github.com/mobo-open-source/mobo_barcode.git
   cd mobo_barcode
   ```

2. **Install dependencies**
   ```bash
   flutter pub get
   ```

3. **Run the application**
   ```bash
   flutter run
   ```

### Android Permissions

The following permissions are required and declared in `AndroidManifest.xml`:
- `CAMERA` — barcode and QR code scanning
- `VIBRATE` — haptic feedback on scan
- `INTERNET` — Odoo RPC communication
- `USE_BIOMETRIC` / `USE_FINGERPRINT` — biometric login

### iOS Permissions

Ensure the following keys are present in `ios/Runner/Info.plist`:
- `NSCameraUsageDescription` — required for barcode scanning
- `NSFaceIDUsageDescription` — required for Face ID authentication

##  Usage

To get started with Mobo Barcode:

1. **Open the App**: Launch Mobo Barcode on your mobile device.
2. **Setup Server**: Enter your Odoo server URL (e.g. `https://mycompany.odoo.com`).
3. **Select Database**: Choose the appropriate database for your company.
4. **Login**: Enter your Odoo credentials (including 2FA if enabled).
5. **Select Company**: Pick your active company if multi-company is configured.
6. **Scan & Operate**: Use the scan tab to scan barcodes, or browse operations to process pickings and manufacturing orders.

##  Roadmap

Future improvements planned for Mobo Barcode:
- [ ] **Offline Support**: Queue operations locally and sync automatically when connectivity is restored.
- [ ] **Replenishment Management**: Trigger and manage replenishment rules directly from the app.
- [ ] **AI Support**: Intelligent stock predictions and optimised replenishment suggestions.
- [ ] **Tablet Layout**: Optimised split-pane UI for tablet and landscape usage.

##  Contributing

We welcome contributions to improve Mobo Barcode!
1. Fork the project.
2. Create your feature branch (`git checkout -b feature/NewFeature`).
3. Commit your changes (`git commit -m 'Add NewFeature'`).
4. Push to the branch (`git push origin feature/NewFeature`).
5. Open a Pull Request.

Please read [CONTRIBUTING.md](CONTRIBUTING.md) first. Report security problems as described in [SECURITY.md](SECURITY.md).

##  License
See the [LICENSE](LICENSE) file for the main license and [THIRD_PARTY_LICENSES.md](THIRD_PARTY_LICENSES.md) for details on included dependencies and their respective licenses.

##  Maintainers
**Team Mobo at Cybrosys Technologies**
- Email: [mobo@cybrosys.com](mailto:mobo@cybrosys.com)
- Website: [cybrosys.com](https://www.cybrosys.com)
