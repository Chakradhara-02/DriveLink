DriveLink Receiver for Windows x64

Extract the entire ZIP to a local folder, then start DriveLink Receiver.exe.
Keep the _internal directory next to the executable.

The Mock backend works without a driver. For ETS2 output, install the matching
signed Windows x64 vJoy driver separately, then configure device 1 with X, Y, Z
and 16 buttons. Use 14 buttons if camera swipe is disabled. Under Controller,
open Controller diagnostics to select vJoy and check capabilities.

On a private Wi-Fi or USB tethered network, select the matching adapter in
Settings, enable LAN, and start the receiver. Open Pairing to show the QR code.
The default ports are TCP 48100, UDP 48101, and discovery UDP 48102.

The receiver is portable and its executable is unsigned. This archive does
not install a driver or modify the game. The optional SCS telemetry plugin
and its installation instructions are provided separately.

Third-party notices are under Notices. The Qt DLLs are dynamically loaded.
Qt and PySide6 source and licensing information:
https://www.qt.io/licensing/open-source-lgpl-obligations
https://code.qt.io/cgit/pyside/pyside-setup.git/

Setup, source, and ETS2 control mappings:
https://github.com/Chakradhara-02/DriveLink
