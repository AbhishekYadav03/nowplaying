import 'dart:convert';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:collection/collection.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:nowplaying/features/auth/domain/user_model.dart';
import 'package:nowplaying/features/birthday/domain/birthday_model.dart';
import 'package:nowplaying/features/media/domain/now_playing_model.dart';
import 'package:nowplaying/features/period_tracker/domain/period_tracker_model.dart';
import 'package:nowplaying/shared/domain/relationship_date_model.dart';

final firestoreServiceProvider = Provider<FirestoreService>((ref) {
  return FirestoreService();
});

final userStreamProvider = StreamProvider.family<UserModel?, String>((ref, uid) {
  return ref.watch(firestoreServiceProvider).userStream(uid);
});

final friendsStatusStreamProvider = StreamProvider.family<List<UserModel>, String>((ref, uid) {
  return ref.watch(firestoreServiceProvider).friendsStatusStream(uid);
});

final periodTrackerStreamProvider = StreamProvider.family<PeriodTrackerModel?, String>((ref, uid) {
  return ref.watch(firestoreServiceProvider).periodTrackerStream(uid);
});

final periodLogsStreamProvider = StreamProvider.family<List<PeriodLogModel>, String>((ref, uid) {
  return ref.watch(firestoreServiceProvider).periodLogsStream(uid);
});

class FirestoreService {
  final _db = FirebaseFirestore.instance;

  // ImgBB API Key
  static const String _imgbbKey = 'c435430f2b8a8675d73ce0f2e9b18915';

  String? _cachedGasUrl;

  // ── Users ─────────────────────────────────────────────────────────────────

  Future<void> upsertUser(User user, {String? displayName, String? appVersion}) async {
    final userRef = _db.collection('users').doc(user.uid);
    final userDoc = await userRef.get();

    final Map<String, dynamic> data = {
      'lastLogin': FieldValue.serverTimestamp(),
      'lastSeen': FieldValue.serverTimestamp(),
      'friendCode': user.uid.substring(0, 8).toUpperCase(),
    };

    if (appVersion != null) {
      data['appVersion'] = appVersion;
    }

    if (!userDoc.exists) {
      data['displayName'] = displayName ?? user.displayName ?? 'User ${user.uid.substring(0, 4).toUpperCase()}';
      data['photoURL'] = user.photoURL;
      data['createdAt'] = FieldValue.serverTimestamp();
      data['friends'] = [];
      data['isSharingEnabled'] = true;
      await userRef.set(data);
    } else {
      final existingData = userDoc.data()!;
      if (existingData['photoURL'] == null && user.photoURL != null) {
        data['photoURL'] = user.photoURL;
      }
      if (existingData['displayName'] == null) {
        data['displayName'] = displayName ?? user.displayName ?? 'User ${user.uid.substring(0, 4).toUpperCase()}';
      }
      await userRef.update(data);
    }
  }

  Future<void> setPartner(String myUid, String partnerUid) async {
    await _db.collection('users').doc(myUid).update({'partnerId': partnerUid});
    await _db.collection('users').doc(partnerUid).update({'partnerId': myUid});
  }

  Future<void> updateGender(String uid, String gender) async {
    await _db.collection('users').doc(uid).update({'gender': gender});
  }

  Future<String?> _getGasUrl() async {
    if (_cachedGasUrl != null) return _cachedGasUrl;
    try {
      final doc = await _db.collection('config').doc('notifications').get();
      _cachedGasUrl = doc.data()?['gasUrl'];
      return _cachedGasUrl;
    } catch (e) {
      debugPrint('Error fetching GAS URL: $e');
      return null;
    }
  }

  Future<void> _triggerGasNotification(Map<String, dynamic> body) async {
    final url = await _getGasUrl();
    if (url == null || url.isEmpty || url.contains('YOUR_GOOGLE')) return;
    try {
      await http.post(Uri.parse(url), body: jsonEncode(body));
    } catch (e) {
      debugPrint('GAS Notification Error: $e');
    }
  }

  Future<void> updateLastSeen(String uid) async {
    await _db.collection('users').doc(uid).update({'lastSeen': FieldValue.serverTimestamp()});
  }

  Future<void> updateFcmToken(String uid, String token) async {
    final userRef = _db.collection('users').doc(uid);
    final doc = await userRef.get();

    final bool isFirstToken = doc.exists && (doc.data() as Map<String, dynamic>)['fcmToken'] == null;

    await userRef.update({'fcmToken': token});

    if (isFirstToken) {
      _triggerGasNotification({
        'action': 'welcomeUser',
        'fcmToken': token,
        'title': '🎵 Welcome to NowPlaying!',
        'body': 'Add friends and start sharing what you\'re listening to.',
      });
    }
  }

  Future<void> updateSharingEnabled(String uid, bool enabled) async {
    await _db.collection('users').doc(uid).update({'isSharingEnabled': enabled});
    if (!enabled) {
      await _db.collection('nowplaying').doc(uid).set({'isActive': false}, SetOptions(merge: true));
    }
  }

  Future<String> updateProfilePhoto(String uid, File file) async {
    final request = http.MultipartRequest('POST', Uri.parse('https://api.imgbb.com/1/upload?key=$_imgbbKey'));
    request.files.add(await http.MultipartFile.fromPath('image', file.path));

    final response = await request.send();
    if (response.statusCode != 200) {
      throw Exception('Failed to upload image to ImgBB');
    }

    final responseData = await response.stream.bytesToString();
    final jsonResponse = jsonDecode(responseData);
    final url = jsonResponse['data']['url'] as String;

    await _db.collection('users').doc(uid).update({'photoURL': url});

    try {
      await FirebaseAuth.instance.currentUser?.updatePhotoURL(url);
    } catch (e) {
      debugPrint('Failed to sync photo URL to Firebase Auth: $e');
    }

    return url;
  }

  Stream<UserModel?> userStream(String uid) {
    return _db
        .collection('users')
        .doc(uid)
        .snapshots()
        .map((snap) {
          if (!snap.exists) return null;
          return UserModel.fromFirestore(snap);
        })
        .distinct((prev, next) => prev == next);
  }

  Future<UserModel?> getUser(String uid) async {
    final doc = await _db.collection('users').doc(uid).get();
    if (!doc.exists) return null;
    return UserModel.fromFirestore(doc);
  }

  // ── Friends ───────────────────────────────────────────────────────────────

  Future<void> addFriend(String myUid, String friendUid) async {
    final batch = _db.batch();
    batch.update(_db.collection('users').doc(myUid), {
      'friends': FieldValue.arrayUnion([friendUid]),
    });
    batch.update(_db.collection('users').doc(friendUid), {
      'friends': FieldValue.arrayUnion([myUid]),
    });
    await batch.commit();
  }

  Future<void> removeFriend(String myUid, String friendUid) async {
    final batch = _db.batch();
    batch.update(_db.collection('users').doc(myUid), {
      'friends': FieldValue.arrayRemove([friendUid]),
    });
    batch.update(_db.collection('users').doc(friendUid), {
      'friends': FieldValue.arrayRemove([myUid]),
    });
    await batch.commit();
  }

  Stream<List<UserModel>> friendsStatusStream(String uid) {
    return _db
        .collection('users')
        .doc(uid)
        .snapshots()
        .map((snap) {
          if (!snap.exists) return <String>[];
          final data = snap.data();
          return List<String>.from(data?['friends'] ?? []);
        })
        .distinct((prev, next) => listEquals(prev, next))
        .asyncExpand((friends) {
          if (friends.isEmpty) return Stream.value([]);
          final batch = friends.take(30).toList();
          return _db
              .collection('users')
              .where(FieldPath.documentId, whereIn: batch)
              .snapshots()
              .map((snap) => snap.docs.map(UserModel.fromFirestore).toList());
        });
  }

  Future<UserModel?> findUserByCode(String code) async {
    final snap = await _db.collection('users').where('friendCode', isEqualTo: code).limit(1).get();
    if (snap.docs.isEmpty) return null;
    return UserModel.fromFirestore(snap.docs.first);
  }

  // ── Relationship Dates ───────────────────────────────────────────────────

  Stream<List<RelationshipDateModel>> datesStream(String uid, String friendId) {
    return _db
        .collection('users')
        .doc(uid)
        .collection('dates')
        .where('friendId', isEqualTo: friendId)
        .orderBy('createdAt', descending: true)
        .snapshots()
        .map((snap) => snap.docs.map(RelationshipDateModel.fromFirestore).toList());
  }

  Future<void> addDate(String uid, RelationshipDateModel date) async {
    await _db.collection('users').doc(uid).collection('dates').add(date.toMap());
  }

  Future<void> updateDate(String uid, RelationshipDateModel date) async {
    await _db.collection('users').doc(uid).collection('dates').doc(date.id).update(date.toMap());
  }

  Future<void> deleteDate(String uid, String dateId) async {
    await _db.collection('users').doc(uid).collection('dates').doc(dateId).delete();
  }

  // ── Period Tracker ───────────────────────────────────────────────────────

  Stream<PeriodTrackerModel?> periodTrackerStream(String uid) {
    return _db.collection('users').doc(uid).collection('period_tracker').doc('settings').snapshots().map((snap) {
      if (!snap.exists) return null;
      return PeriodTrackerModel.fromFirestore(snap);
    });
  }

  Future<void> updatePeriodTracker(String uid, PeriodTrackerModel model) async {
    await _db.collection('users').doc(uid).collection('period_tracker').doc('settings').set(model.toMap());
  }

  Stream<List<PeriodLogModel>> periodLogsStream(String uid) {
    return _db
        .collection('users')
        .doc(uid)
        .collection('period_logs')
        .orderBy('startDate', descending: true)
        .snapshots()
        .map((snap) => snap.docs.map(PeriodLogModel.fromFirestore).toList());
  }

  Future<void> _syncLatestPeriodToTracker(String uid) async {
    final latestSnap = await _db
        .collection('users')
        .doc(uid)
        .collection('period_logs')
        .orderBy('startDate', descending: true)
        .limit(1)
        .get();
    final trackerDoc = await _db.collection('users').doc(uid).collection('period_tracker').doc('settings').get();
    final currentTracker = trackerDoc.exists ? PeriodTrackerModel.fromFirestore(trackerDoc) : const PeriodTrackerModel();

    if (latestSnap.docs.isEmpty) {
      await updatePeriodTracker(
        uid,
        PeriodTrackerModel(
          lastPeriodStart: null,
          lastPeriodEnd: null,
          cycleLength: currentTracker.cycleLength,
          periodDuration: currentTracker.periodDuration,
        ),
      );
      return;
    }

    final latestLog = PeriodLogModel.fromFirestore(latestSnap.docs.first);
    await updatePeriodTracker(
      uid,
      currentTracker.copyWith(lastPeriodStart: latestLog.startDate, lastPeriodEnd: latestLog.endDate),
    );
  }

  Future<void> addPeriodLog(String uid, PeriodLogModel log) async {
    await _db.collection('users').doc(uid).collection('period_logs').add(log.toMap());
    await _syncLatestPeriodToTracker(uid);
  }

  Future<void> updatePeriodLog(String uid, PeriodLogModel log) async {
    await _db.collection('users').doc(uid).collection('period_logs').doc(log.id).update({
      'startDate': Timestamp.fromDate(log.startDate),
      'endDate': Timestamp.fromDate(log.endDate),
    });
    await _syncLatestPeriodToTracker(uid);
  }

  Future<void> deletePeriodLog(String uid, String logId) async {
    await _db.collection('users').doc(uid).collection('period_logs').doc(logId).delete();
    await _syncLatestPeriodToTracker(uid);
  }

  // ── Now Playing ───────────────────────────────────────────────────────────

  Future<void> updateNowPlaying(NowPlayingModel info) async {
    await _db.collection('nowplaying').doc(info.uid).set(info.toMap(), SetOptions(merge: true));
  }

  Future<void> clearNowPlaying(String uid) async {
    await _db.collection('nowplaying').doc(uid).set({
      'isActive': false,
      'updatedAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
  }

  Stream<NowPlayingModel?> myNowPlayingStream(String uid) {
    return _db.collection('nowplaying').doc(uid).snapshots().map((snap) {
      if (!snap.exists) return null;
      return NowPlayingModel.fromFirestore(snap);
    });
  }

  Stream<List<NowPlayingModel>> friendsFeedStream(String uid) {
    final equality = const DeepCollectionEquality();

    return _db
        .collection('users')
        .doc(uid)
        .snapshots()
        .map((snap) {
          if (!snap.exists) return <String>[];
          final data = snap.data();
          return List<String>.from(data?['friends'] ?? []);
        })
        .distinct((prev, next) => listEquals(prev, next))
        .asyncExpand((friends) {
          if (friends.isEmpty) return Stream.value(<NowPlayingModel>[]);

          final batch = friends.take(30).toList();

          return _db
              .collection('nowplaying')
              .where(FieldPath.documentId, whereIn: batch)
              .where('isActive', isEqualTo: true)
              .orderBy('updatedAt', descending: true)
              .snapshots()
              .asyncMap((snap) async {
                if (snap.docs.isEmpty) return <NowPlayingModel>[];
                final uids = snap.docs.map((d) => d.id).toList();
                final userDocs = await _db.collection('users').where(FieldPath.documentId, whereIn: uids).get();
                final userMap = {for (final u in userDocs.docs) u.id: u.data()};

                return snap.docs
                    .where((d) {
                      final u = userMap[d.id];
                      return u?['isSharingEnabled'] ?? true;
                    })
                    .map((d) {
                      final u = userMap[d.id];
                      return NowPlayingModel.fromFirestore(d, userName: u?['displayName'], userPhoto: u?['photoURL']);
                    })
                    .toList();
              })
              .distinct((prev, next) => equality.equals(prev, next));
        });
  }

  // ── Reactions & Remote Control ────────────────────────────────────────────

  Future<void> sendReaction(String toUid, String emoji) async {
    final fromUid = FirebaseAuth.instance.currentUser?.uid;
    if (fromUid == null || fromUid == toUid) return;

    await _db.collection('nowplaying').doc(toUid).collection('reactions').add({
      'fromUid': fromUid,
      'emoji': emoji,
      'createdAt': FieldValue.serverTimestamp(),
    });

    try {
      final toUser = await getUser(toUid);
      final fromUser = await getUser(fromUid);
      final npSnap = await _db.collection('nowplaying').doc(toUid).get();

      if (toUser?.fcmToken != null) {
        final track = npSnap.data()?['title'] ?? 'your track';
        final fromName = fromUser?.displayName ?? 'A friend';
        _triggerGasNotification({
          'action': 'sendReaction',
          'fcmToken': toUser!.fcmToken,
          'title': '$emoji $fromName reacted!',
          'body': '$fromName reacted to your track "$track"',
          'fromUid': fromUid,
        });
      }
    } catch (e) {
      debugPrint('Failed to send reaction notification: $e');
    }
  }

  Future<void> dedicateSong(String fromUid, String toUid, String trackName) async {
    try {
      final toUser = await getUser(toUid);
      final fromUser = await getUser(fromUid);

      if (toUser?.fcmToken != null) {
        final fromName = fromUser?.displayName ?? 'Someone';
        await _triggerGasNotification({
          'action': 'dedicateSong',
          'fcmToken': toUser!.fcmToken,
          'title': 'Song Dedication 🎵',
          'body': '$fromName thinks of you when listening to "$trackName" 🎶',
        });
      }
    } catch (e) {
      debugPrint('Failed to dedicate song: $e');
    }
  }

  Future<void> triggerMediaControl(String fcmToken, String command) async {
    final fromUid = FirebaseAuth.instance.currentUser?.uid;
    final fromUser = fromUid != null ? await getUser(fromUid) : null;
    final fromName = fromUser?.displayName ?? 'A friend';

    await _triggerGasNotification({
      'fcmToken': fcmToken,
      'action': 'media_control',
      'command': command,
      'title': 'Remote Control 🎮',
      'body': '$fromName ${_getCommandLabel(command)} your music',
    });
  }

  String _getCommandLabel(String command) {
    switch (command) {
      case 'play':
        return 'resumed';
      case 'pause':
        return 'paused';
      case 'skipNext':
        return 'skipped to next track';
      case 'skipPrevious':
        return 'went to previous track';
      default:
        return 'controlled';
    }
  }

  Stream<List<ReactionModel>> reactionsStream(String uid) {
    return _db
        .collection('nowplaying')
        .doc(uid)
        .collection('reactions')
        .orderBy('createdAt', descending: true)
        .limit(20)
        .snapshots()
        .map((snap) => snap.docs.map(ReactionModel.fromFirestore).toList());
  }

  // ── Config ────────────────────────────────────────────────────────────────

  Stream<List<String>> emojisStream() {
    return _db.collection('config').doc('emojis').snapshots().map((snap) {
      if (!snap.exists) return ['🔥', '❤️', '😮', '🎉', '👏', '💜'];
      final data = snap.data();
      return List<String>.from(data?['list'] ?? ['🔥', '❤️', '😮', '🎉', '👏', '💜']);
    });
  }

  // ── Birthday Experience ──────────────────────────────────────────────────

  Stream<BirthdayConfig> globalBirthdayConfigStream() {
    return _db.collection('config').doc('birthday').snapshots().map((snap) {
      return BirthdayConfig.fromFirestore(snap);
    });
  }

  Stream<BirthdayConfig> birthdayConfigStream(String uid) {
    return _db.collection('users').doc(uid).collection('birthday').doc('config').snapshots().map((snap) {
      if (!snap.exists) return BirthdayConfig(enabled: false, year: DateTime.now().year);
      return BirthdayConfig.fromFirestore(snap);
    });
  }

  Future<BirthdayConfig> getBirthdayConfig(String uid) async {
    final snap = await _db.collection('users').doc(uid).collection('birthday').doc('config').get();
    return BirthdayConfig.fromFirestore(snap);
  }

  Future<void> updateBirthdayConfig(String uid, BirthdayConfig config) async {
    final batch = _db.batch();
    batch.set(_db.collection('users').doc(uid).collection('birthday').doc('config'), config.toMap());
    batch.update(_db.collection('users').doc(uid), {
      'isBirthdayEnabled': config.enabled,
      'birthdayYear': config.year,
    });
    await batch.commit();
  }

  Stream<BirthdayContent> birthdayContentStream(String uid) {
    return _db.collection('users').doc(uid).collection('birthday').doc('content').snapshots().map((snap) {
      if (!snap.exists) return BirthdayContent.defaultContent();
      return BirthdayContent.fromFirestore(snap);
    });
  }

  Future<BirthdayContent> getBirthdayContent(String uid) async {
    final snap = await _db.collection('users').doc(uid).collection('birthday').doc('content').get();

    if (!snap.exists) {
      return BirthdayContent.defaultContent();
    }

    return BirthdayContent.fromFirestore(snap);
  }

  Future<void> updateBirthdayContent(String uid, BirthdayContent content) async {
    await _db.collection('users').doc(uid).collection('birthday').doc('content').set(content.toMap());
  }

  Future<void> updateBirthdayCompleted(String uid, int year) async {
    await _db.collection('users').doc(uid).update({'birthdayCompleted': year});
  }

  Future<void> updatePartnerBirthday(String uid, DateTime? birthday) async {
    await _db.collection('users').doc(uid).update({
      'partnerBirthday': birthday != null ? Timestamp.fromDate(birthday) : null,
    });
  }
}


