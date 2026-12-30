import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_nas/services/upload_plan.dart';

void main() {
  late Directory tmp;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('upload_plan_test');
  });

  tearDown(() {
    tmp.deleteSync(recursive: true);
  });

  File write(String relative, [String body = 'x']) {
    final file = File('${tmp.path}/$relative')..createSync(recursive: true);
    file.writeAsStringSync(body);
    return file;
  }

  test('a single file goes to the top level', () async {
    final file = write('a.txt');
    final plan = await planUpload([file.path]);
    expect(plan.folders, isEmpty);
    expect(plan.files.single.name, 'a.txt');
    expect(plan.files.single.remoteDir, '');
    expect(plan.files.single.localPath, file.path);
  });

  test('a folder keeps its name and every level inside it', () async {
    write('Trip/one.jpg');
    write('Trip/day2/two.jpg');
    write('Trip/day2/raw/three.raw');
    Directory('${tmp.path}/Trip/empty').createSync();
    final plan = await planUpload(['${tmp.path}/Trip']);
    expect(plan.folders, ['Trip', 'Trip/day2', 'Trip/empty', 'Trip/day2/raw']);
    final byName = {for (final f in plan.files) f.name: f.remoteDir};
    expect(byName, {
      'one.jpg': 'Trip',
      'two.jpg': 'Trip/day2',
      'three.raw': 'Trip/day2/raw',
    });
  });

  test('parents are created before their children', () async {
    write('A/b/c/d.txt');
    final plan = await planUpload(['${tmp.path}/A']);
    for (final folder in plan.folders) {
      final slash = folder.lastIndexOf('/');
      if (slash > 0) {
        expect(plan.folders.indexOf(folder.substring(0, slash)),
            lessThan(plan.folders.indexOf(folder)));
      }
    }
  });

  test('system clutter is skipped', () async {
    write('Docs/.DS_Store');
    write('Docs/keep.txt');
    final plan = await planUpload(['${tmp.path}/Docs']);
    expect(plan.files.map((f) => f.name), ['keep.txt']);
  });

  test('files and folders can be mixed, and missing paths are ignored',
      () async {
    final file = write('solo.txt');
    write('Dir/in.txt');
    final plan = await planUpload(
        [file.path, '${tmp.path}/Dir', '${tmp.path}/not-there']);
    expect(plan.files.map((f) => f.name).toSet(), {'solo.txt', 'in.txt'});
    expect(plan.folders, ['Dir']);
  });

  test('nothing real gives an empty plan', () async {
    final plan = await planUpload(['${tmp.path}/nope']);
    expect(plan.isEmpty, isTrue);
  });

  test('joinRemote leaves out empty parts', () {
    expect(joinRemote('', 'A/b'), 'A/b');
    expect(joinRemote('Photos', ''), 'Photos');
    expect(joinRemote('Photos', 'A/b'), 'Photos/A/b');
  });
}
