enum AppTypeface {
  lxgwWenKai('霞鹜文楷屏幕版', 'LXGWWenKaiScreen'),
  system('系统字体', null);

  const AppTypeface(this.label, this.family);
  final String label;
  final String? family;

  static AppTypeface fromRecord(Object? value) =>
      AppTypeface.values.where((font) => font.name == value).firstOrNull ??
      AppTypeface.lxgwWenKai;
}
