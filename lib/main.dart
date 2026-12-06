import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

// ============================================================================
// FIREBASE CONFIGURATION (Singapore Server)
// ============================================================================
const String kFirebaseBaseUrl =
    'https://tecpropawning-default-rtdb.asia-southeast1.firebasedatabase.app';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const TecProPawningApp());
}

class TecProPawningApp extends StatefulWidget {
  const TecProPawningApp({super.key});

  @override
  State<TecProPawningApp> createState() => _TecProPawningAppState();
}

class _TecProPawningAppState extends State<TecProPawningApp> {
  bool _isDarkMode = true;

  void _toggleTheme() {
    setState(() {
      _isDarkMode = !_isDarkMode;
    });
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'TecPro Pawning System',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: _isDarkMode ? Brightness.dark : Brightness.light,
        colorSchemeSeed: const Color(0xFFD4AF37),
        useMaterial3: true,
        fontFamily: 'Segoe UI',
      ),
      home: LicenseGate(
        isDarkMode: _isDarkMode,
        onToggleTheme: _toggleTheme,
      ),
    );
  }
}

// ============================================================================
// DEVICE FINGERPRINT & LICENSE ACTIVATION GATE (1 PC LOCK)
// ============================================================================
class LicenseGate extends StatefulWidget {
  final bool isDarkMode;
  final VoidCallback onToggleTheme;

  const LicenseGate({
    super.key,
    required this.isDarkMode,
    required this.onToggleTheme,
  });

  @override
  State<LicenseGate> createState() => _LicenseGateState();
}

class _LicenseGateState extends State<LicenseGate> {
  bool _checking = true;
  bool _isActivated = false;
  String _licenseKey = '';
  String _shopName = '';
  String _deviceId = '';
  String _errorMsg = '';

  final _shopCtrl = TextEditingController();
  final _keyCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _initDeviceAndLicense();
  }

  Future<String> _getOrCreateDeviceId(SharedPreferences prefs) async {
    String? id = prefs.getString('tecpro_device_id');
    if (id == null || id.isEmpty) {
      final host = Platform.localHostname.replaceAll(RegExp(r'[^a-zA-Z0-9]'), '');
      final rand = Random.secure().nextInt(899999) + 100000;
      id = '${host.isEmpty ? "PC" : host}-$rand';
      await prefs.setString('tecpro_device_id', id);
    }
    return id;
  }

  Future<void> _initDeviceAndLicense() async {
    final prefs = await SharedPreferences.getInstance();
    _deviceId = await _getOrCreateDeviceId(prefs);

    final savedKey = prefs.getString('activated_license_key') ?? '';
    final savedShop = prefs.getString('shopName') ?? '';

    if (savedKey.isEmpty) {
      setState(() {
        _checking = false;
        _isActivated = false;
      });
      return;
    }

    try {
      final uri = Uri.parse(
          '$kFirebaseBaseUrl/licenses/${Uri.encodeComponent(savedKey)}.json');
      final res = await http.get(uri).timeout(const Duration(seconds: 7));
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        if (data != null && data is Map && data['active'] == true) {
          final lockedDevice = data['device_id']?.toString() ?? '';
          if (lockedDevice.isNotEmpty && lockedDevice != _deviceId) {
            setState(() {
              _errorMsg =
                  'Security Alert: License is locked to another PC ($lockedDevice).';
              _checking = false;
              _isActivated = false;
            });
            return;
          }

          setState(() {
            _licenseKey = savedKey;
            _shopName = savedShop;
            _isActivated = true;
            _checking = false;
          });
          return;
        } else {
          setState(() {
            _errorMsg =
                'License suspended or expired. Contact Aruna Ruwandeepa.';
            _checking = false;
            _isActivated = false;
          });
          return;
        }
      }
    } catch (_) {
      // Offline grace mode if already activated on this PC
      setState(() {
        _licenseKey = savedKey;
        _shopName = savedShop;
        _isActivated = true;
        _checking = false;
      });
      return;
    }

    setState(() {
      _checking = false;
      _isActivated = false;
    });
  }

  Future<void> _activateLicense() async {
    final shop = _shopCtrl.text.trim();
    final key = _keyCtrl.text.trim().toUpperCase();

    if (shop.isEmpty || key.isEmpty) {
      setState(() => _errorMsg = 'Please enter both Shop Name and License Key.');
      return;
    }

    setState(() {
      _checking = true;
      _errorMsg = '';
    });

    try {
      final uri = Uri.parse(
          '$kFirebaseBaseUrl/licenses/${Uri.encodeComponent(key)}.json');
      final res = await http.get(uri).timeout(const Duration(seconds: 8));

      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        if (data != null && data is Map && data['active'] == true) {
          final lockedDevice = data['device_id']?.toString() ?? '';

          // Enforce 1-PC Device Lock
          if (lockedDevice.isNotEmpty && lockedDevice != _deviceId) {
            setState(() {
              _errorMsg =
                  'This License Key is already activated on another computer ($lockedDevice).';
              _checking = false;
            });
            return;
          }

          // Bind License Key to this PC
          await http.patch(
            uri,
            body: jsonEncode({
              'device_id': _deviceId,
              'assigned_shop': shop,
              'activated_at':
                  DateFormat('yyyy-MM-dd HH:mm').format(DateTime.now()),
            }),
          );

          final prefs = await SharedPreferences.getInstance();
          await prefs.setString('activated_license_key', key);
          await prefs.setString('shopName', shop);

          setState(() {
            _licenseKey = key;
            _shopName = shop;
            _isActivated = true;
            _checking = false;
          });
          return;
        } else {
          setState(() {
            _errorMsg =
                'Invalid or inactive License Key. Contact Aruna Ruwandeepa.';
            _checking = false;
          });
          return;
        }
      } else {
        setState(() {
          _errorMsg = 'Security verification failed (${res.statusCode}).';
          _checking = false;
        });
      }
    } catch (_) {
      setState(() {
        _errorMsg =
            'Internet connection required for secure license activation.';
        _checking = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_checking) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      );
    }

    if (_isActivated) {
      return MainShell(
        isDarkMode: widget.isDarkMode,
        onToggleTheme: widget.onToggleTheme,
        licenseKey: _licenseKey,
        deviceId: _deviceId,
        initialShopName: _shopName,
        onLicenseRevoked: () {
          setState(() {
            _isActivated = false;
            _errorMsg = 'License deactivated by administrator.';
          });
        },
      );
    }

    return Scaffold(
      body: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF0F172A), Color(0xFF1E293B), Color(0xFF111827)],
          ),
        ),
        child: Center(
          child: SizedBox(
            width: 470,
            child: GlassCard(
              borderColor: const Color(0xFFD4AF37).withOpacity(0.6),
              padding: const EdgeInsets.all(32),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: const Color(0xFFD4AF37).withOpacity(0.2),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: const Icon(Icons.verified_user_outlined,
                        color: Color(0xFFD4AF37), size: 38),
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    'TECPRO PAWNING SYSTEM',
                    style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 1.1),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Device ID: $_deviceId',
                    style: const TextStyle(fontSize: 12, color: Colors.amber),
                  ),
                  const SizedBox(height: 22),
                  TextField(
                    controller: _shopCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Pawning Center / Shop Name',
                      prefixIcon: Icon(Icons.store),
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: _keyCtrl,
                    textCapitalization: TextCapitalization.characters,
                    decoration: const InputDecoration(
                      labelText: 'License Key (e.g. TP-2026-8899)',
                      prefixIcon: Icon(Icons.vpn_key),
                      border: OutlineInputBorder(),
                    ),
                  ),
                  if (_errorMsg.isNotEmpty) ...[
                    const SizedBox(height: 14),
                    Text(
                      _errorMsg,
                      style: const TextStyle(
                          color: Colors.redAccent, fontSize: 13),
                      textAlign: TextAlign.center,
                    ),
                  ],
                  const SizedBox(height: 22),
                  SizedBox(
                    width: double.infinity,
                    height: 48,
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xFFD4AF37),
                        foregroundColor: Colors.black,
                      ),
                      onPressed: _activateLicense,
                      icon: const Icon(Icons.lock_open),
                      label: const Text(
                        'Verify & Bind License to This PC',
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
                    ),
                  ),
                  const SizedBox(height: 20),
                  const Text(
                    'Developed by Aruna Ruwandeepa\narunaruwandeepamarambage@gmail.com',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 11, color: Colors.grey),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ============================================================================
// DATA MODELS
// ============================================================================
class CustomerModel {
  final String nic;
  final String name;
  final String phone;
  final String address;

  CustomerModel({
    required this.nic,
    required this.name,
    required this.phone,
    required this.address,
  });

  Map<String, dynamic> toJson() => {
        'nic': nic,
        'name': name,
        'phone': phone,
        'address': address,
      };

  factory CustomerModel.fromJson(String nic, Map<String, dynamic> json) {
    return CustomerModel(
      nic: nic,
      name: json['name']?.toString() ?? '',
      phone: json['phone']?.toString() ?? '',
      address: json['address']?.toString() ?? '',
    );
  }
}

class PawnTicket {
  final String ticketId;
  final String nic;
  final String customerName;
  final String customerPhone;
  final String customerAddress;
  final String itemDescription;
  final String karat;
  final double grossWeight;
  final double netWeight;
  final double loanAmount;
  final double interestRate;
  final String interestType;
  final int durationMonths;
  final String pawnDate;
  final String dueDate;
  final String status;
  final double totalInterestPaid;
  final String? redeemedDate;

  PawnTicket({
    required this.ticketId,
    required this.nic,
    required this.customerName,
    required this.customerPhone,
    required this.customerAddress,
    required this.itemDescription,
    required this.karat,
    required this.grossWeight,
    required this.netWeight,
    required this.loanAmount,
    required this.interestRate,
    required this.interestType,
    required this.durationMonths,
    required this.pawnDate,
    required this.dueDate,
    required this.status,
    this.totalInterestPaid = 0.0,
    this.redeemedDate,
  });

  Map<String, dynamic> toJson() => {
        'ticketId': ticketId,
        'nic': nic,
        'customerName': customerName,
        'customerPhone': customerPhone,
        'customerAddress': customerAddress,
        'itemDescription': itemDescription,
        'karat': karat,
        'grossWeight': grossWeight,
        'netWeight': netWeight,
        'loanAmount': loanAmount,
        'interestRate': interestRate,
        'interestType': interestType,
        'durationMonths': durationMonths,
        'pawnDate': pawnDate,
        'dueDate': dueDate,
        'status': status,
        'totalInterestPaid': totalInterestPaid,
        'redeemedDate': redeemedDate,
      };

  factory PawnTicket.fromJson(String id, Map<String, dynamic> json) {
    return PawnTicket(
      ticketId: id,
      nic: json['nic']?.toString() ?? '',
      customerName: json['customerName']?.toString() ?? '',
      customerPhone: json['customerPhone']?.toString() ?? '',
      customerAddress: json['customerAddress']?.toString() ?? '',
      itemDescription: json['itemDescription']?.toString() ?? '',
      karat: json['karat']?.toString() ?? '22K',
      grossWeight: (json['grossWeight'] as num?)?.toDouble() ?? 0.0,
      netWeight: (json['netWeight'] as num?)?.toDouble() ?? 0.0,
      loanAmount: (json['loanAmount'] as num?)?.toDouble() ?? 0.0,
      interestRate: (json['interestRate'] as num?)?.toDouble() ?? 2.5,
      interestType: json['interestType']?.toString() ?? 'DAILY',
      durationMonths: (json['durationMonths'] as num?)?.toInt() ?? 3,
      pawnDate: json['pawnDate']?.toString() ??
          DateFormat('yyyy-MM-dd').format(DateTime.now()),
      dueDate: json['dueDate']?.toString() ??
          DateFormat('yyyy-MM-dd').format(DateTime.now()),
      status: json['status']?.toString() ?? 'ACTIVE',
      totalInterestPaid: (json['totalInterestPaid'] as num?)?.toDouble() ?? 0.0,
      redeemedDate: json['redeemedDate']?.toString(),
    );
  }

  double calculateAccruedInterest() {
    if (status == 'REDEEMED') return 0.0;
    final start = DateTime.tryParse(pawnDate) ?? DateTime.now();
    final now = DateTime.now();
    final diffDays = now.difference(start).inDays;
    final effectiveDays = diffDays < 1 ? 1 : diffDays;

    double grossInterest = 0.0;
    if (interestType == 'DAILY') {
      grossInterest =
          loanAmount * (interestRate / 100.0) * (effectiveDays / 30.0);
    } else {
      int months = (effectiveDays / 30.0).ceil();
      if (months < 1) months = 1;
      grossInterest = loanAmount * (interestRate / 100.0) * months;
    }

    final balance = grossInterest - totalInterestPaid;
    return balance > 0 ? balance : 0.0;
  }

  bool isOverdue() {
    if (status != 'ACTIVE') return false;
    final due = DateTime.tryParse(dueDate);
    if (due == null) return false;
    final today = DateTime(
        DateTime.now().year, DateTime.now().month, DateTime.now().day);
    return today.isAfter(due);
  }
}

// ============================================================================
// MAIN SHELL & SHOP-ISOLATED CLOUD SYNC
// ============================================================================
class MainShell extends StatefulWidget {
  final bool isDarkMode;
  final VoidCallback onToggleTheme;
  final String licenseKey;
  final String deviceId;
  final String initialShopName;
  final VoidCallback onLicenseRevoked;

  const MainShell({
    super.key,
    required this.isDarkMode,
    required this.onToggleTheme,
    required this.licenseKey,
    required this.deviceId,
    required this.initialShopName,
    required this.onLicenseRevoked,
  });

  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell> {
  int _selectedIndex = 0;
  bool _isLoading = true;
  bool _isOnline = true;

  late String _shopName;
  String _shopAddress = 'Main Street, Colombo';
  String _shopPhone = '077 000 0000';
  String _adminPin = '1234';
  String _printerMode = '80MM';

  Map<String, CustomerModel> _customers = {};
  List<PawnTicket> _tickets = [];

  // Isolated shop node path protected by Firebase Rules
  String get _shopNodeUrl =>
      '$kFirebaseBaseUrl/shops/${Uri.encodeComponent(widget.licenseKey)}';

  @override
  void initState() {
    super.initState();
    _shopName = widget.initialShopName.isNotEmpty
        ? widget.initialShopName
        : 'TecPro Gold & Pawning Center';
    _loadLocalSettings().then((_) => _syncFromFirebase());
  }

  Future<void> _loadLocalSettings() async {
    final prefs = await SharedPreferences.getInstance();
    setState(() {
      _shopName = prefs.getString('shopName') ?? _shopName;
      _shopAddress = prefs.getString('shopAddress') ?? _shopAddress;
      _shopPhone = prefs.getString('shopPhone') ?? _shopPhone;
      _adminPin = prefs.getString('adminPin') ?? _adminPin;
      _printerMode = prefs.getString('printerMode') ?? _printerMode;
    });
  }

  Future<void> _saveLocalSettings() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('shopName', _shopName);
    await prefs.setString('shopAddress', _shopAddress);
    await prefs.setString('shopPhone', _shopPhone);
    await prefs.setString('adminPin', _adminPin);
    await prefs.setString('printerMode', _printerMode);
  }

  Future<void> _syncFromFirebase() async {
    setState(() => _isLoading = true);
    try {
      final res = await http
          .get(Uri.parse('$_shopNodeUrl.json'))
          .timeout(const Duration(seconds: 8));

      if (res.statusCode == 401 || res.statusCode == 403) {
        widget.onLicenseRevoked();
        return;
      }

      if (res.statusCode == 200) {
        final raw = jsonDecode(res.body);
        final Map<String, CustomerModel> loadedCustomers = {};
        final List<PawnTicket> loadedTickets = [];

        if (raw != null && raw is Map<String, dynamic>) {
          if (raw['settings'] is Map) {
            final s = raw['settings'] as Map<String, dynamic>;
            if (s['shopName'] != null && s['shopName'].toString().isNotEmpty) {
              _shopName = s['shopName'].toString();
            }
            if (s['shopAddress'] != null &&
                s['shopAddress'].toString().isNotEmpty) {
              _shopAddress = s['shopAddress'].toString();
            }
            if (s['shopPhone'] != null &&
                s['shopPhone'].toString().isNotEmpty) {
              _shopPhone = s['shopPhone'].toString();
            }
          }

          if (raw['customers'] is Map) {
            final cMap = raw['customers'] as Map<String, dynamic>;
            cMap.forEach((key, val) {
              if (val is Map<String, dynamic>) {
                loadedCustomers[key] = CustomerModel.fromJson(key, val);
              }
            });
          }

          if (raw['tickets'] is Map) {
            final tMap = raw['tickets'] as Map<String, dynamic>;
            tMap.forEach((key, val) {
              if (val is Map<String, dynamic>) {
                loadedTickets.add(PawnTicket.fromJson(key, val));
              }
            });
          }
        }

        loadedTickets.sort((a, b) => b.ticketId.compareTo(a.ticketId));

        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('cached_data_${widget.licenseKey}', res.body);

        setState(() {
          _customers = loadedCustomers;
          _tickets = loadedTickets;
          _isOnline = true;
          _isLoading = false;
        });
      } else {
        await _loadFromCache();
      }
    } catch (_) {
      await _loadFromCache();
    }
  }

  Future<void> _loadFromCache() async {
    final prefs = await SharedPreferences.getInstance();
    final cached = prefs.getString('cached_data_${widget.licenseKey}');
    final Map<String, CustomerModel> loadedCustomers = {};
    final List<PawnTicket> loadedTickets = [];

    if (cached != null && cached != 'null') {
      final raw = jsonDecode(cached);
      if (raw is Map<String, dynamic>) {
        if (raw['customers'] is Map) {
          (raw['customers'] as Map<String, dynamic>).forEach((k, v) {
            if (v is Map<String, dynamic>) {
              loadedCustomers[k] = CustomerModel.fromJson(k, v);
            }
          });
        }
        if (raw['tickets'] is Map) {
          (raw['tickets'] as Map<String, dynamic>).forEach((k, v) {
            if (v is Map<String, dynamic>) {
              loadedTickets.add(PawnTicket.fromJson(k, v));
            }
          });
        }
      }
    }

    loadedTickets.sort((a, b) => b.ticketId.compareTo(a.ticketId));
    setState(() {
      _customers = loadedCustomers;
      _tickets = loadedTickets;
      _isOnline = false;
      _isLoading = false;
    });
  }

  Future<bool> _saveNewPawn(CustomerModel customer, PawnTicket ticket) async {
    try {
      final custUri = Uri.parse(
          '$_shopNodeUrl/customers/${Uri.encodeComponent(customer.nic)}.json');
      final tickUri = Uri.parse(
          '$_shopNodeUrl/tickets/${Uri.encodeComponent(ticket.ticketId)}.json');

      final r1 = await http.put(custUri, body: jsonEncode(customer.toJson()));
      final r2 = await http.put(tickUri, body: jsonEncode(ticket.toJson()));

      if (r1.statusCode == 200 && r2.statusCode == 200) {
        await _syncFromFirebase();
        return true;
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> _updateTicket(PawnTicket ticket) async {
    try {
      final tickUri = Uri.parse(
          '$_shopNodeUrl/tickets/${Uri.encodeComponent(ticket.ticketId)}.json');
      final res = await http.put(tickUri, body: jsonEncode(ticket.toJson()));
      if (res.statusCode == 200) {
        await _syncFromFirebase();
        return true;
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> _deleteTicket(String ticketId) async {
    try {
      final tickUri = Uri.parse(
          '$_shopNodeUrl/tickets/${Uri.encodeComponent(ticketId)}.json');
      final res = await http.delete(tickUri);
      if (res.statusCode == 200) {
        await _syncFromFirebase();
        return true;
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  Future<void> _updateRemoteSettings() async {
    await _saveLocalSettings();
    try {
      final uri = Uri.parse('$_shopNodeUrl/settings.json');
      await http.patch(
        uri,
        body: jsonEncode({
          'shopName': _shopName,
          'shopAddress': _shopAddress,
          'shopPhone': _shopPhone,
          'licenseKey': widget.licenseKey,
          'deviceId': widget.deviceId,
        }),
      );
    } catch (_) {}
  }

  String _generateNextTicketId() {
    final year = DateTime.now().year;
    int maxNum = 1000;
    for (final t in _tickets) {
      final parts = t.ticketId.split('-');
      if (parts.isNotEmpty) {
        final numVal = int.tryParse(parts.last);
        if (numVal != null && numVal >= maxNum) {
          maxNum = numVal + 1;
        }
      }
    }
    return 'PW-$year-$maxNum';
  }

  @override
  Widget build(BuildContext context) {
    final bgGradient = widget.isDarkMode
        ? const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF0F172A), Color(0xFF1E293B), Color(0xFF111827)],
          )
        : const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFFF8FAFC), Color(0xFFE2E8F0), Color(0xFFF1F5F9)],
          );

    return Scaffold(
      body: Container(
        decoration: BoxDecoration(gradient: bgGradient),
        child: Row(
          children: [
            NavigationRail(
              extended: MediaQuery.of(context).size.width > 1100,
              backgroundColor: widget.isDarkMode
                  ? Colors.black.withOpacity(0.35)
                  : Colors.white.withOpacity(0.65),
              selectedIndex: _selectedIndex,
              onDestinationSelected: (idx) =>
                  setState(() => _selectedIndex = idx),
              leading: Padding(
                padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 12),
                child: Column(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: const Color(0xFFD4AF37).withOpacity(0.2),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                            color: const Color(0xFFD4AF37).withOpacity(0.6)),
                      ),
                      child: const Icon(Icons.diamond_outlined,
                          color: Color(0xFFD4AF37), size: 28),
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'TECPRO PAWNING',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 12,
                        letterSpacing: 1.1,
                      ),
                    ),
                  ],
                ),
              ),
              destinations: const [
                NavigationRailDestination(
                  icon: Icon(Icons.dashboard_outlined),
                  selectedIcon: Icon(Icons.dashboard),
                  label: Text('Dashboard'),
                ),
                NavigationRailDestination(
                  icon: Icon(Icons.add_circle_outline),
                  selectedIcon: Icon(Icons.add_circle),
                  label: Text('New Pawn'),
                ),
                NavigationRailDestination(
                  icon: Icon(Icons.payments_outlined),
                  selectedIcon: Icon(Icons.payments),
                  label: Text('Redeem & Pay'),
                ),
                NavigationRailDestination(
                  icon: Icon(Icons.receipt_long_outlined),
                  selectedIcon: Icon(Icons.receipt_long),
                  label: Text('All Tickets'),
                ),
                NavigationRailDestination(
                  icon: Icon(Icons.settings_outlined),
                  selectedIcon: Icon(Icons.settings),
                  label: Text('Settings & About'),
                ),
              ],
              trailing: Expanded(
                child: Align(
                  alignment: Alignment.bottomCenter,
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 16),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          tooltip: 'Sync Cloud Database',
                          onPressed: _syncFromFirebase,
                          icon: Icon(
                            _isOnline ? Icons.cloud_done : Icons.cloud_off,
                            color: _isOnline ? Colors.greenAccent : Colors.orange,
                          ),
                        ),
                        IconButton(
                          tooltip: 'Toggle Dark/Light Theme',
                          onPressed: widget.onToggleTheme,
                          icon: Icon(widget.isDarkMode
                              ? Icons.light_mode
                              : Icons.dark_mode),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),

            Expanded(
              child: Column(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 24, vertical: 14),
                    decoration: BoxDecoration(
                      border: Border(
                        bottom: BorderSide(
                          color: Colors.grey.withOpacity(0.2),
                        ),
                      ),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _shopName,
                              style: const TextStyle(
                                  fontSize: 20, fontWeight: FontWeight.bold),
                            ),
                            Text(
                              '$_shopAddress  |  Tel: $_shopPhone',
                              style: TextStyle(
                                  fontSize: 12,
                                  color: Colors.grey.shade400),
                            ),
                          ],
                        ),
                        Row(
                          children: [
                            Chip(
                              avatar: Icon(
                                Icons.verified_user,
                                size: 14,
                                color: _isOnline ? Colors.green : Colors.orange,
                              ),
                              label: Text(_isOnline
                                  ? 'Secured & Synced'
                                  : 'Offline Mode'),
                            ),
                            const SizedBox(width: 12),
                            Text(
                              DateFormat('EEE, dd MMM yyyy').format(DateTime.now()),
                              style: const TextStyle(fontWeight: FontWeight.w600),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),

                  Expanded(
                    child: _isLoading
                        ? const Center(child: CircularProgressIndicator())
                        : IndexedStack(
                            index: _selectedIndex,
                            children: [
                              DashboardScreen(
                                tickets: _tickets,
                                onNavigate: (idx) =>
                                    setState(() => _selectedIndex = idx),
                                onPrintTicket: (t) => ReceiptPrinter.printTicket(
                                  ticket: t,
                                  shopName: _shopName,
                                  shopAddress: _shopAddress,
                                  shopPhone: _shopPhone,
                                  printerMode: _printerMode,
                                  receiptTitle: 'PAWN TICKET COPY',
                                ),
                              ),
                              NewPawnScreen(
                                nextTicketId: _generateNextTicketId(),
                                existingCustomers: _customers,
                                onSavePawn: (cust, tick) async {
                                  final ok = await _saveNewPawn(cust, tick);
                                  if (ok && mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(
                                        content: Text(
                                            'Pawn Ticket ${tick.ticketId} Saved!'),
                                        backgroundColor: Colors.green,
                                      ),
                                    );
                                    await ReceiptPrinter.printTicket(
                                      ticket: tick,
                                      shopName: _shopName,
                                      shopAddress: _shopAddress,
                                      shopPhone: _shopPhone,
                                      printerMode: _printerMode,
                                      receiptTitle: 'ORIGINAL PAWN TICKET',
                                    );
                                  }
                                  return ok;
                                },
                              ),
                              RedeemScreen(
                                tickets: _tickets,
                                onUpdateTicket: (updated, actionLabel, paidAmt) async {
                                  final ok = await _updateTicket(updated);
                                  if (ok && mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(
                                        content: Text(
                                            '$actionLabel completed for ${updated.ticketId}'),
                                        backgroundColor: Colors.green,
                                      ),
                                    );
                                    await ReceiptPrinter.printTicket(
                                      ticket: updated,
                                      shopName: _shopName,
                                      shopAddress: _shopAddress,
                                      shopPhone: _shopPhone,
                                      printerMode: _printerMode,
                                      receiptTitle: actionLabel.toUpperCase(),
                                      amountPaidNow: paidAmt,
                                    );
                                  }
                                  return ok;
                                },
                              ),
                              AllTicketsScreen(
                                tickets: _tickets,
                                adminPin: _adminPin,
                                shopName: _shopName,
                                onDeleteTicket: _deleteTicket,
                                onPrintTicket: (t) => ReceiptPrinter.printTicket(
                                  ticket: t,
                                  shopName: _shopName,
                                  shopAddress: _shopAddress,
                                  shopPhone: _shopPhone,
                                  printerMode: _printerMode,
                                  receiptTitle: 'PAWN TICKET COPY',
                                ),
                              ),
                              SettingsScreen(
                                shopName: _shopName,
                                shopAddress: _shopAddress,
                                shopPhone: _shopPhone,
                                adminPin: _adminPin,
                                printerMode: _printerMode,
                                licenseKey: widget.licenseKey,
                                deviceId: widget.deviceId,
                                onSaveSettings: (name, addr, phone, pin, mode) async {
                                  setState(() {
                                    _shopName = name;
                                    _shopAddress = addr;
                                    _shopPhone = phone;
                                    _adminPin = pin;
                                    _printerMode = mode;
                                  });
                                  await _updateRemoteSettings();
                                  if (mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(
                                        content: Text('Settings Saved & Synced!'),
                                        backgroundColor: Colors.green,
                                      ),
                                    );
                                  }
                                },
                              ),
                            ],
                          ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ============================================================================
// GLASSMORPHISM CARD WIDGET
// ============================================================================
class GlassCard extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final Color? borderColor;

  const GlassCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(20),
    this.borderColor,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return ClipRRect(
      borderRadius: BorderRadius.circular(18),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
        child: Container(
          padding: padding,
          decoration: BoxDecoration(
            color: isDark
                ? Colors.white.withOpacity(0.06)
                : Colors.white.withOpacity(0.75),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: borderColor ??
                  (isDark
                      ? Colors.white.withOpacity(0.14)
                      : Colors.grey.withOpacity(0.25)),
            ),
          ),
          child: child,
        ),
      ),
    );
  }
}

// ============================================================================
// 1. DASHBOARD SCREEN
// ============================================================================
class DashboardScreen extends StatelessWidget {
  final List<PawnTicket> tickets;
  final Function(int) onNavigate;
  final Function(PawnTicket) onPrintTicket;

  const DashboardScreen({
    super.key,
    required this.tickets,
    required this.onNavigate,
    required this.onPrintTicket,
  });

  @override
  Widget build(BuildContext context) {
    final fmt = NumberFormat('#,##0.00');
    final todayStr = DateFormat('yyyy-MM-dd').format(DateTime.now());

    final activeTickets = tickets.where((t) => t.status == 'ACTIVE').toList();
    final overdueTickets = activeTickets.where((t) => t.isOverdue()).toList();
    final todayNewTickets =
        tickets.where((t) => t.pawnDate == todayStr).toList();
    final todayRedeemed = tickets
        .where((t) => t.status == 'REDEEMED' && t.redeemedDate == todayStr)
        .toList();

    final double totalActiveLoan =
        activeTickets.fold(0.0, (sum, t) => sum + t.loanAmount);
    final double totalActiveGoldGrams =
        activeTickets.fold(0.0, (sum, t) => sum + t.netWeight);
    final double todayLoansGiven =
        todayNewTickets.fold(0.0, (sum, t) => sum + t.loanAmount);
    final double todayRedeemedCapital =
        todayRedeemed.fold(0.0, (sum, t) => sum + t.loanAmount);

    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LayoutBuilder(
            builder: (context, constraints) {
              final crossAxisCount = constraints.maxWidth > 950 ? 4 : 2;
              return GridView.count(
                crossAxisCount: crossAxisCount,
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                crossAxisSpacing: 16,
                mainAxisSpacing: 16,
                childAspectRatio: 2.0,
                children: [
                  _kpiCard(
                    'Active Loan Portfolio',
                    'Rs. ${fmt.format(totalActiveLoan)}',
                    '${activeTickets.length} Active Tickets',
                    Icons.account_balance_wallet,
                    const Color(0xFFD4AF37),
                  ),
                  _kpiCard(
                    'Gold Held in Vault',
                    '${totalActiveGoldGrams.toStringAsFixed(2)} g',
                    'Net Gold Weight',
                    Icons.diamond,
                    Colors.amber,
                  ),
                  _kpiCard(
                    'Today Loans Issued',
                    'Rs. ${fmt.format(todayLoansGiven)}',
                    '${todayNewTickets.length} Tickets Today',
                    Icons.arrow_upward,
                    Colors.blueAccent,
                  ),
                  _kpiCard(
                    'Overdue Alerts',
                    '${overdueTickets.length} Tickets',
                    'Today Redeemed: Rs. ${fmt.format(todayRedeemedCapital)}',
                    Icons.warning_amber_rounded,
                    overdueTickets.isEmpty ? Colors.green : Colors.redAccent,
                  ),
                ],
              );
            },
          ),

          const SizedBox(height: 24),

          Row(
            children: [
              FilledButton.icon(
                style: FilledButton.styleFrom(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
                  backgroundColor: const Color(0xFFD4AF37),
                  foregroundColor: Colors.black,
                ),
                onPressed: () => onNavigate(1),
                icon: const Icon(Icons.add),
                label: const Text('Create New Pawn Ticket',
                    style: TextStyle(fontWeight: FontWeight.bold)),
              ),
              const SizedBox(width: 16),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
                ),
                onPressed: () => onNavigate(2),
                icon: const Icon(Icons.payments),
                label: const Text('Redeem / Collect Interest'),
              ),
            ],
          ),

          const SizedBox(height: 24),

          GlassCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Recent Pawn Transactions',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 16),
                if (tickets.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 24),
                    child: Center(
                      child: Text(
                          'No pawn tickets recorded yet. Click "Create New Pawn Ticket" to start.'),
                    ),
                  )
                else
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: DataTable(
                      columns: const [
                        DataColumn(label: Text('Ticket ID')),
                        DataColumn(label: Text('Customer')),
                        DataColumn(label: Text('NIC')),
                        DataColumn(label: Text('Item & Weight')),
                        DataColumn(label: Text('Loan Amount')),
                        DataColumn(label: Text('Due Date')),
                        DataColumn(label: Text('Status')),
                        DataColumn(label: Text('Receipt')),
                      ],
                      rows: tickets.take(10).map((t) {
                        final overdue = t.isOverdue();
                        return DataRow(cells: [
                          DataCell(Text(t.ticketId,
                              style: const TextStyle(
                                  fontWeight: FontWeight.bold))),
                          DataCell(Text(t.customerName)),
                          DataCell(Text(t.nic)),
                          DataCell(Text(
                              '${t.itemDescription} (${t.karat} - ${t.netWeight}g)')),
                          DataCell(Text('Rs. ${fmt.format(t.loanAmount)}')),
                          DataCell(Text(t.dueDate)),
                          DataCell(
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 10, vertical: 4),
                              decoration: BoxDecoration(
                                color: t.status == 'REDEEMED'
                                    ? Colors.blue.withOpacity(0.2)
                                    : (overdue
                                        ? Colors.red.withOpacity(0.2)
                                        : Colors.green.withOpacity(0.2)),
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Text(
                                t.status == 'REDEEMED'
                                    ? 'REDEEMED'
                                    : (overdue ? 'OVERDUE' : 'ACTIVE'),
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.bold,
                                  color: t.status == 'REDEEMED'
                                      ? Colors.blueAccent
                                      : (overdue
                                          ? Colors.redAccent
                                          : Colors.greenAccent),
                                ),
                              ),
                            ),
                          ),
                          DataCell(
                            IconButton(
                              icon: const Icon(Icons.print, size: 20),
                              onPressed: () => onPrintTicket(t),
                            ),
                          ),
                        ]);
                      }).toList(),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _kpiCard(
      String title, String value, String sub, IconData icon, Color accent) {
    return GlassCard(
      padding: const EdgeInsets.all(16),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: accent.withOpacity(0.15),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Icon(icon, color: accent, size: 28),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(title,
                    style: TextStyle(fontSize: 12, color: Colors.grey.shade400)),
                const SizedBox(height: 4),
                Text(value,
                    style: const TextStyle(
                        fontSize: 18, fontWeight: FontWeight.bold)),
                const SizedBox(height: 2),
                Text(sub,
                    style: TextStyle(fontSize: 11, color: Colors.grey.shade400)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ============================================================================
// 2. NEW PAWN TICKET SCREEN
// ============================================================================
class NewPawnScreen extends StatefulWidget {
  final String nextTicketId;
  final Map<String, CustomerModel> existingCustomers;
  final Future<bool> Function(CustomerModel, PawnTicket) onSavePawn;

  const NewPawnScreen({
    super.key,
    required this.nextTicketId,
    required this.existingCustomers,
    required this.onSavePawn,
  });

  @override
  State<NewPawnScreen> createState() => _NewPawnScreenState();
}

class _NewPawnScreenState extends State<NewPawnScreen> {
  final _formKey = GlobalKey<FormState>();
  final _nicCtrl = TextEditingController();
  final _nameCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _addressCtrl = TextEditingController();

  final _itemCtrl = TextEditingController();
  String _karat = '22K';
  final _grossWeightCtrl = TextEditingController();
  final _netWeightCtrl = TextEditingController();

  final _loanCtrl = TextEditingController();
  final _rateCtrl = TextEditingController(text: '2.5');
  String _interestType = 'DAILY';
  int _durationMonths = 3;
  DateTime _pawnDate = DateTime.now();
  bool _isSaving = false;

  void _onNicChanged(String val) {
    final key = val.trim().toUpperCase();
    if (widget.existingCustomers.containsKey(key)) {
      final c = widget.existingCustomers[key]!;
      _nameCtrl.text = c.name;
      _phoneCtrl.text = c.phone;
      _addressCtrl.text = c.address;
    }
  }

  double get _monthlyInterestPreview {
    final loan = double.tryParse(_loanCtrl.text) ?? 0.0;
    final rate = double.tryParse(_rateCtrl.text) ?? 0.0;
    return loan * (rate / 100.0);
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _isSaving = true);

    final nic = _nicCtrl.text.trim().toUpperCase();
    final customer = CustomerModel(
      nic: nic,
      name: _nameCtrl.text.trim(),
      phone: _phoneCtrl.text.trim(),
      address: _addressCtrl.text.trim(),
    );

    final due = DateTime(
      _pawnDate.year,
      _pawnDate.month + _durationMonths,
      _pawnDate.day,
    );

    final ticket = PawnTicket(
      ticketId: widget.nextTicketId,
      nic: nic,
      customerName: customer.name,
      customerPhone: customer.phone,
      customerAddress: customer.address,
      itemDescription: _itemCtrl.text.trim(),
      karat: _karat,
      grossWeight: double.tryParse(_grossWeightCtrl.text) ?? 0.0,
      netWeight: double.tryParse(_netWeightCtrl.text) ?? 0.0,
      loanAmount: double.tryParse(_loanCtrl.text) ?? 0.0,
      interestRate: double.tryParse(_rateCtrl.text) ?? 2.5,
      interestType: _interestType,
      durationMonths: _durationMonths,
      pawnDate: DateFormat('yyyy-MM-dd').format(_pawnDate),
      dueDate: DateFormat('yyyy-MM-dd').format(due),
      status: 'ACTIVE',
    );

    final success = await widget.onSavePawn(customer, ticket);
    setState(() => _isSaving = false);

    if (success) {
      _nicCtrl.clear();
      _nameCtrl.clear();
      _phoneCtrl.clear();
      _addressCtrl.clear();
      _itemCtrl.clear();
      _grossWeightCtrl.clear();
      _netWeightCtrl.clear();
      _loanCtrl.clear();
    }
  }

  @override
  Widget build(BuildContext context) {
    final fmt = NumberFormat('#,##0.00');
    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Form(
        key: _formKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  'Issue New Pawn Ticket',
                  style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
                ),
                Chip(
                  label: Text(
                    'Next Ticket: ${widget.nextTicketId}',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 20),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  flex: 3,
                  child: Column(
                    children: [
                      GlassCard(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text('1. Customer Details',
                                style: TextStyle(
                                    fontSize: 16, fontWeight: FontWeight.bold)),
                            const SizedBox(height: 14),
                            Row(
                              children: [
                                Expanded(
                                  child: TextFormField(
                                    controller: _nicCtrl,
                                    onChanged: _onNicChanged,
                                    decoration: const InputDecoration(
                                      labelText: 'NIC Number *',
                                      border: OutlineInputBorder(),
                                    ),
                                    validator: (v) =>
                                        v == null || v.trim().isEmpty
                                            ? 'Required'
                                            : null,
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: TextFormField(
                                    controller: _phoneCtrl,
                                    decoration: const InputDecoration(
                                      labelText: 'Mobile Number *',
                                      border: OutlineInputBorder(),
                                    ),
                                    validator: (v) =>
                                        v == null || v.trim().isEmpty
                                            ? 'Required'
                                            : null,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            TextFormField(
                              controller: _nameCtrl,
                              decoration: const InputDecoration(
                                labelText: 'Full Name *',
                                border: OutlineInputBorder(),
                              ),
                              validator: (v) => v == null || v.trim().isEmpty
                                  ? 'Required'
                                  : null,
                            ),
                            const SizedBox(height: 12),
                            TextFormField(
                              controller: _addressCtrl,
                              decoration: const InputDecoration(
                                labelText: 'Address',
                                border: OutlineInputBorder(),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),
                      GlassCard(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text('2. Gold Article Details',
                                style: TextStyle(
                                    fontSize: 16, fontWeight: FontWeight.bold)),
                            const SizedBox(height: 14),
                            Row(
                              children: [
                                Expanded(
                                  flex: 2,
                                  child: TextFormField(
                                    controller: _itemCtrl,
                                    decoration: const InputDecoration(
                                      labelText:
                                          'Item Description (e.g. Gold Chain, Ring) *',
                                      border: OutlineInputBorder(),
                                    ),
                                    validator: (v) =>
                                        v == null || v.trim().isEmpty
                                            ? 'Required'
                                            : null,
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: DropdownButtonFormField<String>(
                                    value: _karat,
                                    decoration: const InputDecoration(
                                      labelText: 'Karat',
                                      border: OutlineInputBorder(),
                                    ),
                                    items: ['24K', '22K', '21K', '18K']
                                        .map((k) => DropdownMenuItem(
                                            value: k, child: Text(k)))
                                        .toList(),
                                    onChanged: (v) =>
                                        setState(() => _karat = v!),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            Row(
                              children: [
                                Expanded(
                                  child: TextFormField(
                                    controller: _grossWeightCtrl,
                                    keyboardType: TextInputType.number,
                                    decoration: const InputDecoration(
                                      labelText: 'Gross Weight (grams)',
                                      border: OutlineInputBorder(),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: TextFormField(
                                    controller: _netWeightCtrl,
                                    keyboardType: TextInputType.number,
                                    decoration: const InputDecoration(
                                      labelText: 'Net Gold Weight (grams) *',
                                      border: OutlineInputBorder(),
                                    ),
                                    validator: (v) =>
                                        (double.tryParse(v ?? '') ?? 0) <= 0
                                            ? 'Enter valid weight'
                                            : null,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),

                const SizedBox(width: 20),

                Expanded(
                  flex: 2,
                  child: GlassCard(
                    borderColor: const Color(0xFFD4AF37).withOpacity(0.5),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('3. Loan & Interest Terms',
                            style: TextStyle(
                                fontSize: 16, fontWeight: FontWeight.bold)),
                        const SizedBox(height: 16),
                        TextFormField(
                          controller: _loanCtrl,
                          keyboardType: TextInputType.number,
                          onChanged: (_) => setState(() {}),
                          decoration: const InputDecoration(
                            labelText: 'Loan Amount (Rs.) *',
                            border: OutlineInputBorder(),
                            prefixText: 'Rs. ',
                          ),
                          validator: (v) =>
                              (double.tryParse(v ?? '') ?? 0) <= 0
                                  ? 'Enter loan amount'
                                  : null,
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: TextFormField(
                                controller: _rateCtrl,
                                keyboardType: TextInputType.number,
                                onChanged: (_) => setState(() {}),
                                decoration: const InputDecoration(
                                  labelText: 'Monthly Interest % *',
                                  border: OutlineInputBorder(),
                                  suffixText: '%',
                                ),
                                validator: (v) =>
                                    (double.tryParse(v ?? '') ?? -1) < 0
                                        ? 'Invalid rate'
                                        : null,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: DropdownButtonFormField<String>(
                                value: _interestType,
                                decoration: const InputDecoration(
                                  labelText: 'Interest Method',
                                  border: OutlineInputBorder(),
                                ),
                                items: const [
                                  DropdownMenuItem(
                                      value: 'DAILY',
                                      child: Text('Daily Basis')),
                                  DropdownMenuItem(
                                      value: 'MONTHLY',
                                      child: Text('Monthly Basis')),
                                ],
                                onChanged: (v) =>
                                    setState(() => _interestType = v!),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: DropdownButtonFormField<int>(
                                value: _durationMonths,
                                decoration: const InputDecoration(
                                  labelText: 'Period (Months)',
                                  border: OutlineInputBorder(),
                                ),
                                items: [1, 3, 6, 12]
                                    .map((m) => DropdownMenuItem(
                                        value: m, child: Text('$m Months')))
                                    .toList(),
                                onChanged: (v) =>
                                    setState(() => _durationMonths = v!),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: InkWell(
                                onTap: () async {
                                  final picked = await showDatePicker(
                                    context: context,
                                    initialDate: _pawnDate,
                                    firstDate: DateTime(2020),
                                    lastDate: DateTime(2035),
                                  );
                                  if (picked != null) {
                                    setState(() => _pawnDate = picked);
                                  }
                                },
                                child: InputDecorator(
                                  decoration: const InputDecoration(
                                    labelText: 'Pawn Date',
                                    border: OutlineInputBorder(),
                                  ),
                                  child: Text(DateFormat('yyyy-MM-dd')
                                      .format(_pawnDate)),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 20),
                        Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: const Color(0xFFD4AF37).withOpacity(0.15),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              const Text('Est. Monthly Interest:'),
                              Text(
                                'Rs. ${fmt.format(_monthlyInterestPreview)}',
                                style: const TextStyle(
                                    fontWeight: FontWeight.bold, fontSize: 16),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 20),
                        SizedBox(
                          width: double.infinity,
                          height: 50,
                          child: FilledButton.icon(
                            style: FilledButton.styleFrom(
                              backgroundColor: const Color(0xFFD4AF37),
                              foregroundColor: Colors.black,
                            ),
                            onPressed: _isSaving ? null : _submit,
                            icon: const Icon(Icons.save_alt),
                            label: Text(
                              _isSaving
                                  ? 'Saving & Opening Receipt...'
                                  : 'Save Pawn Ticket & Print Receipt',
                              style:
                                  const TextStyle(fontWeight: FontWeight.bold),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

// ============================================================================
// 3. REDEEM & INTEREST PAYMENT SCREEN
// ============================================================================
class RedeemScreen extends StatefulWidget {
  final List<PawnTicket> tickets;
  final Future<bool> Function(PawnTicket, String, double) onUpdateTicket;

  const RedeemScreen({
    super.key,
    required this.tickets,
    required this.onUpdateTicket,
  });

  @override
  State<RedeemScreen> createState() => _RedeemScreenState();
}

class _RedeemScreenState extends State<RedeemScreen> {
  final _searchCtrl = TextEditingController();
  PawnTicket? _selectedTicket;
  bool _processing = false;

  @override
  Widget build(BuildContext context) {
    final fmt = NumberFormat('#,##0.00');
    final query = _searchCtrl.text.trim().toLowerCase();

    final activeMatches = widget.tickets.where((t) {
      if (t.status != 'ACTIVE') return false;
      if (query.isEmpty) return true;
      return t.ticketId.toLowerCase().contains(query) ||
          t.nic.toLowerCase().contains(query) ||
          t.customerName.toLowerCase().contains(query);
    }).toList();

    return Padding(
      padding: const EdgeInsets.all(24),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            flex: 2,
            child: GlassCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Search Active Pawn Ticket',
                      style:
                          TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _searchCtrl,
                    onChanged: (_) => setState(() {}),
                    decoration: const InputDecoration(
                      hintText: 'Enter Ticket ID, NIC, or Name...',
                      prefixIcon: Icon(Icons.search),
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Expanded(
                    child: ListView.separated(
                      itemCount: activeMatches.length,
                      separatorBuilder: (_, __) => const Divider(height: 1),
                      itemBuilder: (context, i) {
                        final t = activeMatches[i];
                        final isSelected =
                            _selectedTicket?.ticketId == t.ticketId;
                        return ListTile(
                          selected: isSelected,
                          title: Text('${t.ticketId} - ${t.customerName}',
                              style:
                                  const TextStyle(fontWeight: FontWeight.bold)),
                          subtitle: Text(
                              'NIC: ${t.nic} | Loan: Rs. ${fmt.format(t.loanAmount)}'),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: () => setState(() => _selectedTicket = t),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),

          const SizedBox(width: 24),

          Expanded(
            flex: 3,
            child: _selectedTicket == null
                ? const GlassCard(
                    child: Center(
                      child: Padding(
                        padding: EdgeInsets.all(40),
                        child: Text(
                            'Select an active ticket from the left to calculate interest or redeem.'),
                      ),
                    ),
                  )
                : _buildSettlementCard(_selectedTicket!, fmt),
          ),
        ],
      ),
    );
  }

  Widget _buildSettlementCard(PawnTicket t, NumberFormat fmt) {
    final accruedInterest = t.calculateAccruedInterest();
    final totalPayable = t.loanAmount + accruedInterest;
    final daysElapsed = DateTime.now()
        .difference(DateTime.tryParse(t.pawnDate) ?? DateTime.now())
        .inDays;

    return GlassCard(
      borderColor: const Color(0xFFD4AF37).withOpacity(0.5),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('Ticket: ${t.ticketId}',
                  style: const TextStyle(
                      fontSize: 22, fontWeight: FontWeight.bold)),
              Chip(label: Text('${t.interestRate}% (${t.interestType})')),
            ],
          ),
          const Divider(height: 24),
          _row('Customer Name', '${t.customerName} (${t.nic})'),
          _row('Gold Article',
              '${t.itemDescription} (${t.karat} - ${t.netWeight}g)'),
          _row('Pawn Date / Due Date', '${t.pawnDate}  to  ${t.dueDate}'),
          _row('Days Elapsed', '${daysElapsed < 1 ? 1 : daysElapsed} Days'),
          const Divider(height: 24),
          _row('Principal Loan Amount', 'Rs. ${fmt.format(t.loanAmount)}'),
          _row('Interest Paid Previously',
              'Rs. ${fmt.format(t.totalInterestPaid)}'),
          _row('Current Accrued Interest',
              'Rs. ${fmt.format(accruedInterest)}',
              isHighlight: true),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Colors.green.withOpacity(0.15),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.greenAccent.withOpacity(0.5)),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text('TOTAL FULL REDEMPTION:',
                    style:
                        TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                Text('Rs. ${fmt.format(totalPayable)}',
                    style: const TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.bold,
                        color: Colors.greenAccent)),
              ],
            ),
          ),
          const SizedBox(height: 24),
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    backgroundColor: Colors.green,
                  ),
                  onPressed: _processing
                      ? null
                      : () async {
                          setState(() => _processing = true);
                          final updated = PawnTicket(
                            ticketId: t.ticketId,
                            nic: t.nic,
                            customerName: t.customerName,
                            customerPhone: t.customerPhone,
                            customerAddress: t.customerAddress,
                            itemDescription: t.itemDescription,
                            karat: t.karat,
                            grossWeight: t.grossWeight,
                            netWeight: t.netWeight,
                            loanAmount: t.loanAmount,
                            interestRate: t.interestRate,
                            interestType: t.interestType,
                            durationMonths: t.durationMonths,
                            pawnDate: t.pawnDate,
                            dueDate: t.dueDate,
                            status: 'REDEEMED',
                            totalInterestPaid:
                                t.totalInterestPaid + accruedInterest,
                            redeemedDate: DateFormat('yyyy-MM-dd')
                                .format(DateTime.now()),
                          );
                          await widget.onUpdateTicket(
                              updated, 'Full Redemption Receipt', totalPayable);
                          setState(() {
                            _processing = false;
                            _selectedTicket = null;
                          });
                        },
                  icon: const Icon(Icons.check_circle),
                  label: const Text('Full Redeem & Release Gold',
                      style: TextStyle(fontWeight: FontWeight.bold)),
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                  ),
                  onPressed: _processing || accruedInterest <= 0
                      ? null
                      : () async {
                          setState(() => _processing = true);
                          final newDue = DateTime.now()
                              .add(Duration(days: 30 * t.durationMonths));
                          final updated = PawnTicket(
                            ticketId: t.ticketId,
                            nic: t.nic,
                            customerName: t.customerName,
                            customerPhone: t.customerPhone,
                            customerAddress: t.customerAddress,
                            itemDescription: t.itemDescription,
                            karat: t.karat,
                            grossWeight: t.grossWeight,
                            netWeight: t.netWeight,
                            loanAmount: t.loanAmount,
                            interestRate: t.interestRate,
                            interestType: t.interestType,
                            durationMonths: t.durationMonths,
                            pawnDate: t.pawnDate,
                            dueDate: DateFormat('yyyy-MM-dd').format(newDue),
                            status: 'ACTIVE',
                            totalInterestPaid:
                                t.totalInterestPaid + accruedInterest,
                          );
                          await widget.onUpdateTicket(updated,
                              'Interest Renewal Receipt', accruedInterest);
                          setState(() {
                            _processing = false;
                            _selectedTicket = updated;
                          });
                        },
                  icon: const Icon(Icons.autorenew),
                  label: const Text('Pay Interest Only (Renew)'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _row(String k, String v, {bool isHighlight = false}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(k, style: TextStyle(color: Colors.grey.shade400)),
          Text(
            v,
            style: TextStyle(
              fontWeight: FontWeight.bold,
              fontSize: isHighlight ? 16 : 14,
              color: isHighlight ? Colors.amberAccent : null,
            ),
          ),
        ],
      ),
    );
  }
}

// ============================================================================
// 4. ALL TICKETS & OVERDUE ALERTS SCREEN
// ============================================================================
class AllTicketsScreen extends StatefulWidget {
  final List<PawnTicket> tickets;
  final String adminPin;
  final String shopName;
  final Future<bool> Function(String) onDeleteTicket;
  final Function(PawnTicket) onPrintTicket;

  const AllTicketsScreen({
    super.key,
    required this.tickets,
    required this.adminPin,
    required this.shopName,
    required this.onDeleteTicket,
    required this.onPrintTicket,
  });

  @override
  State<AllTicketsScreen> createState() => _AllTicketsScreenState();
}

class _AllTicketsScreenState extends State<AllTicketsScreen> {
  String _filter = 'ALL';
  final _searchCtrl = TextEditingController();

  Future<void> _sendWhatsAppReminder(PawnTicket t) async {
    String phone = t.customerPhone.replaceAll(RegExp(r'[^0-9]'), '');
    if (phone.startsWith('0')) {
      phone = '94${phone.substring(1)}';
    }
    final fmt = NumberFormat('#,##0.00');
    final interest = t.calculateAccruedInterest();
    final msg = Uri.encodeComponent(
      'Dear ${t.customerName},\n'
      'Reminder from ${widget.shopName}:\n'
      'Your Pawn Ticket *${t.ticketId}* (Loan: Rs. ${fmt.format(t.loanAmount)}) '
      'has due date *${t.dueDate}*.\n'
      'Accrued Interest: Rs. ${fmt.format(interest)}.\n'
      'Please visit us to renew or redeem your article. Thank you.',
    );
    final url = Uri.parse('https://wa.me/$phone?text=$msg');
    if (await canLaunchUrl(url)) {
      await launchUrl(url, mode: LaunchMode.externalApplication);
    }
  }

  Future<void> _confirmDelete(PawnTicket t) async {
    final pinCtrl = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Delete Ticket ${t.ticketId}?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('Enter Admin PIN to permanently delete this record:'),
            const SizedBox(height: 12),
            TextField(
              controller: pinCtrl,
              obscureText: true,
              decoration: const InputDecoration(
                labelText: 'Admin PIN',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () {
              if (pinCtrl.text.trim() == widget.adminPin) {
                Navigator.pop(ctx, true);
              }
            },
            child: const Text('Delete'),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      await widget.onDeleteTicket(t.ticketId);
    }
  }

  @override
  Widget build(BuildContext context) {
    final fmt = NumberFormat('#,##0.00');
    final q = _searchCtrl.text.trim().toLowerCase();

    final filtered = widget.tickets.where((t) {
      if (_filter == 'ACTIVE' && t.status != 'ACTIVE') return false;
      if (_filter == 'OVERDUE' && !t.isOverdue()) return false;
      if (_filter == 'REDEEMED' && t.status != 'REDEEMED') return false;
      if (q.isNotEmpty) {
        return t.ticketId.toLowerCase().contains(q) ||
            t.nic.toLowerCase().contains(q) ||
            t.customerName.toLowerCase().contains(q);
      }
      return true;
    }).toList();

    return Padding(
      padding: const EdgeInsets.all(24),
      child: GlassCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: 'ALL', label: Text('All')),
                    ButtonSegment(value: 'ACTIVE', label: Text('Active')),
                    ButtonSegment(value: 'OVERDUE', label: Text('Overdue')),
                    ButtonSegment(value: 'REDEEMED', label: Text('Redeemed')),
                  ],
                  selected: {_filter},
                  onSelectionChanged: (s) => setState(() => _filter = s.first),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: TextField(
                    controller: _searchCtrl,
                    onChanged: (_) => setState(() {}),
                    decoration: const InputDecoration(
                      hintText: 'Filter by Ticket ID, NIC, or Customer...',
                      prefixIcon: Icon(Icons.search),
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Expanded(
              child: SingleChildScrollView(
                scrollDirection: Axis.vertical,
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: DataTable(
                    columns: const [
                      DataColumn(label: Text('Ticket ID')),
                      DataColumn(label: Text('Customer & Phone')),
                      DataColumn(label: Text('NIC')),
                      DataColumn(label: Text('Item')),
                      DataColumn(label: Text('Loan')),
                      DataColumn(label: Text('Rate')),
                      DataColumn(label: Text('Due Date')),
                      DataColumn(label: Text('Actions')),
                    ],
                    rows: filtered.map((t) {
                      final overdue = t.isOverdue();
                      return DataRow(
                        color: overdue
                            ? WidgetStateProperty.all(
                                Colors.red.withOpacity(0.1))
                            : null,
                        cells: [
                          DataCell(Text(t.ticketId,
                              style: const TextStyle(
                                  fontWeight: FontWeight.bold))),
                          DataCell(
                              Text('${t.customerName}\n${t.customerPhone}')),
                          DataCell(Text(t.nic)),
                          DataCell(Text(
                              '${t.itemDescription} (${t.karat}, ${t.netWeight}g)')),
                          DataCell(Text('Rs. ${fmt.format(t.loanAmount)}')),
                          DataCell(
                              Text('${t.interestRate}% (${t.interestType})')),
                          DataCell(Text(
                            t.dueDate,
                            style: TextStyle(
                              color: overdue ? Colors.redAccent : null,
                              fontWeight: overdue ? FontWeight.bold : null,
                            ),
                          )),
                          DataCell(
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (t.status == 'ACTIVE')
                                  IconButton(
                                    tooltip: 'Send WhatsApp Reminder',
                                    icon: const Icon(Icons.chat,
                                        color: Colors.greenAccent, size: 20),
                                    onPressed: () => _sendWhatsAppReminder(t),
                                  ),
                                IconButton(
                                  tooltip: 'Print Receipt',
                                  icon: const Icon(Icons.print, size: 20),
                                  onPressed: () => widget.onPrintTicket(t),
                                ),
                                IconButton(
                                  tooltip: 'Delete (Admin PIN)',
                                  icon: const Icon(Icons.delete_outline,
                                      color: Colors.redAccent, size: 20),
                                  onPressed: () => _confirmDelete(t),
                                ),
                              ],
                            ),
                          ),
                        ],
                      );
                    }).toList(),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ============================================================================
// 5. SETTINGS & ABOUT DEVELOPER SCREEN
// ============================================================================
class SettingsScreen extends StatefulWidget {
  final String shopName;
  final String shopAddress;
  final String shopPhone;
  final String adminPin;
  final String printerMode;
  final String licenseKey;
  final String deviceId;
  final Future<void> Function(String, String, String, String, String)
      onSaveSettings;

  const SettingsScreen({
    super.key,
    required this.shopName,
    required this.shopAddress,
    required this.shopPhone,
    required this.adminPin,
    required this.printerMode,
    required this.licenseKey,
    required this.deviceId,
    required this.onSaveSettings,
  });

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late TextEditingController _nameCtrl;
  late TextEditingController _addrCtrl;
  late TextEditingController _phoneCtrl;
  late TextEditingController _pinCtrl;
  late String _printerMode;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.shopName);
    _addrCtrl = TextEditingController(text: widget.shopAddress);
    _phoneCtrl = TextEditingController(text: widget.shopPhone);
    _pinCtrl = TextEditingController(text: widget.adminPin);
    _printerMode = widget.printerMode;
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            flex: 3,
            child: GlassCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Shop & Receipt Configuration',
                      style:
                          TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 20),
                  TextField(
                    controller: _nameCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Pawning Center Name (Printed on Receipt)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: _addrCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Shop Address',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: _phoneCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Contact Number',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _pinCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Admin Delete PIN',
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          value: _printerMode,
                          decoration: const InputDecoration(
                            labelText: 'Receipt Paper Size',
                            border: OutlineInputBorder(),
                          ),
                          items: const [
                            DropdownMenuItem(
                                value: '80MM', child: Text('80mm Thermal POS')),
                            DropdownMenuItem(
                                value: 'A4', child: Text('A4 / A5 Standard')),
                          ],
                          onChanged: (v) => setState(() => _printerMode = v!),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 24),
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 24, vertical: 16),
                      backgroundColor: const Color(0xFFD4AF37),
                      foregroundColor: Colors.black,
                    ),
                    onPressed: () => widget.onSaveSettings(
                      _nameCtrl.text.trim(),
                      _addrCtrl.text.trim(),
                      _phoneCtrl.text.trim(),
                      _pinCtrl.text.trim(),
                      _printerMode,
                    ),
                    icon: const Icon(Icons.save),
                    label: const Text('Save & Sync Settings',
                        style: TextStyle(fontWeight: FontWeight.bold)),
                  ),
                ],
              ),
            ),
          ),

          const SizedBox(width: 24),

          Expanded(
            flex: 2,
            child: GlassCard(
              borderColor: const Color(0xFFD4AF37).withOpacity(0.5),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: const Color(0xFFD4AF37).withOpacity(0.18),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: const Icon(Icons.verified_user,
                            color: Color(0xFFD4AF37), size: 30),
                      ),
                      const SizedBox(width: 14),
                      const Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'About Software',
                            style: TextStyle(
                                fontSize: 18, fontWeight: FontWeight.bold),
                          ),
                          Text(
                            'TecPro Pawning System v1.0.0',
                            style: TextStyle(fontSize: 12, color: Colors.grey),
                          ),
                        ],
                      ),
                    ],
                  ),
                  const Divider(height: 28),
                  _aboutRow(Icons.vpn_key, 'Active License Key',
                      widget.licenseKey),
                  const SizedBox(height: 12),
                  _aboutRow(Icons.computer, 'Registered PC ID',
                      widget.deviceId),
                  const SizedBox(height: 12),
                  _aboutRow(Icons.code, 'Developed By', 'Aruna Ruwandeepa'),
                  const SizedBox(height: 12),
                  _aboutRow(Icons.business, 'Brand', 'TecPro Software Solutions'),
                  const SizedBox(height: 12),
                  _aboutRow(Icons.email_outlined, 'Support Email',
                      'arunaruwandeepamarambage@gmail.com'),
                  const Divider(height: 28),
                  const Text(
                    'Licensed commercial desktop application locked to this hardware ID. Unauthorized redistribution is prohibited.',
                    style: TextStyle(fontSize: 12, color: Colors.grey),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _aboutRow(IconData icon, String label, String value) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 18, color: const Color(0xFFD4AF37)),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label,
                  style: const TextStyle(fontSize: 11, color: Colors.grey)),
              const SizedBox(height: 2),
              Text(value,
                  style: const TextStyle(
                      fontSize: 14, fontWeight: FontWeight.bold)),
            ],
          ),
        ),
      ],
    );
  }
}

// ============================================================================
// THERMAL (80MM) & A4 PDF RECEIPT GENERATOR
// ============================================================================
class ReceiptPrinter {
  static Future<void> printTicket({
    required PawnTicket ticket,
    required String shopName,
    required String shopAddress,
    required String shopPhone,
    required String printerMode,
    required String receiptTitle,
    double? amountPaidNow,
  }) async {
    final doc = pw.Document();
    final fmt = NumberFormat('#,##0.00');
    final pageFormat =
        printerMode == '80MM' ? PdfPageFormat.roll80 : PdfPageFormat.a5;

    doc.addPage(
      pw.Page(
        pageFormat: pageFormat,
        margin: const pw.EdgeInsets.all(12),
        build: (pw.Context context) {
          return pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Center(
                child: pw.Text(
                  shopName.toUpperCase(),
                  style: pw.TextStyle(
                      fontSize: 13, fontWeight: pw.FontWeight.bold),
                ),
              ),
              pw.Center(
                  child: pw.Text(shopAddress,
                      style: const pw.TextStyle(fontSize: 9))),
              pw.Center(
                  child: pw.Text('Tel: $shopPhone',
                      style: const pw.TextStyle(fontSize: 9))),
              pw.Divider(),
              pw.Center(
                child: pw.Text(
                  receiptTitle,
                  style: pw.TextStyle(
                      fontSize: 11, fontWeight: pw.FontWeight.bold),
                ),
              ),
              pw.SizedBox(height: 6),
              _pdfRow('Ticket No:', ticket.ticketId, bold: true),
              _pdfRow('Date:', ticket.pawnDate),
              _pdfRow('Due Date:', ticket.dueDate),
              pw.Divider(),
              _pdfRow('Customer:', ticket.customerName),
              _pdfRow('NIC:', ticket.nic),
              _pdfRow('Phone:', ticket.customerPhone),
              pw.Divider(),
              _pdfRow('Item:', '${ticket.itemDescription} (${ticket.karat})'),
              _pdfRow('Gross / Net Wt:',
                  '${ticket.grossWeight}g / ${ticket.netWeight}g'),
              pw.Divider(),
              _pdfRow('Loan Amount:', 'Rs. ${fmt.format(ticket.loanAmount)}',
                  bold: true),
              _pdfRow('Interest Rate:',
                  '${ticket.interestRate}% / month (${ticket.interestType})'),
              if (amountPaidNow != null)
                _pdfRow('Amount Paid:', 'Rs. ${fmt.format(amountPaidNow)}',
                    bold: true),
              pw.SizedBox(height: 16),
              pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                children: [
                  pw.Text('__________________\nCustomer Sign',
                      style: const pw.TextStyle(fontSize: 8)),
                  pw.Text('__________________\nAuthorized Officer',
                      style: const pw.TextStyle(fontSize: 8)),
                ],
              ),
              pw.SizedBox(height: 8),
              pw.Center(
                child: pw.Text(
                  'Developed by Aruna Ruwandeepa | TecPro Software Solutions',
                  style: const pw.TextStyle(fontSize: 7),
                ),
              ),
            ],
          );
        },
      ),
    );

    final bytes = await doc.save();
    final tempDir = Directory.systemTemp;
    final file = File('${tempDir.path}\\${ticket.ticketId}_Receipt.pdf');
    await file.writeAsBytes(bytes);

    final uri = Uri.file(file.path);
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri);
    }
  }

  static pw.Widget _pdfRow(String label, String value, {bool bold = false}) {
    return pw.Padding(
      padding: const pw.EdgeInsets.symmetric(vertical: 2),
      child: pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        children: [
          pw.Text(label, style: const pw.TextStyle(fontSize: 9)),
          pw.Text(
            value,
            style: pw.TextStyle(
              fontSize: 9,
              fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
            ),
          ),
        ],
      ),
    );
  }
}
