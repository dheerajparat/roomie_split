class User {
  final int id;
  final String email;
  final String username;
  final String fullName;
  final String? upiId;
  final String? phoneNumber;
  final bool upiVerified;
  final DateTime? createdAt;

  User({
    required this.id,
    required this.email,
    required this.username,
    required this.fullName,
    this.upiId,
    this.phoneNumber,
    this.upiVerified = false,
    this.createdAt,
  });

  factory User.fromJson(Map<String, dynamic> json) {
    return User(
      id: json['id'],
      email: json['email'] ?? '',
      username: json['username'] ?? '',
      fullName: json['full_name'] ?? '',
      upiId: json['upi_id']?.toString(),
      phoneNumber: json['phone_number']?.toString(),
      upiVerified: json['upi_verified'] == true,
      createdAt: json['created_at'] != null
          ? DateTime.tryParse(json['created_at'])
          : null,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'email': email,
      'username': username,
      'full_name': fullName,
      'upi_id': upiId,
      'phone_number': phoneNumber,
      'upi_verified': upiVerified,
      'created_at': createdAt?.toIso8601String(),
    };
  }
}
