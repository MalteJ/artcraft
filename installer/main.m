// Craft Installer: installs and updates the Catalina builds of the Craft apps from this repository's
// GitHub releases. Plain AppKit, no dependencies; the compiler checks every call against macOS 10.15.
//
// Without arguments it opens a window. For scripts and tests:
//   --list            installed and available versions
//   --install <app>   install or update one app
// Environment (tests): CRAFT_FEED_URL (releases JSON), CRAFT_APPS_DIR (install folder).
#import <AppKit/AppKit.h>
#import <CommonCrypto/CommonDigest.h>
#import "art.h"

#ifndef REPO
#define REPO @"MalteJ/artcraft"
#endif

static NSString *L(NSString *en, NSString *de) {
  static BOOL german;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ german = [NSLocale.preferredLanguages.firstObject hasPrefix:@"de"]; });
  return german ? de : en;
}

static NSError *fail(NSString *message) {
  return [NSError errorWithDomain:@"CraftInstaller" code:1 userInfo:@{NSLocalizedDescriptionKey : message}];
}

// ---- model ------------------------------------------------------------------------------------

@interface CraftApp : NSObject
@property(copy) NSString *key, *name, *about;             // "photocraft", "PhotoCraft", what it is for
@property(copy) NSString *installed, *available;          // versions; nil = none
@property(copy) NSString *installedPath;
@property(copy) NSURL *image, *checksums;                 // release files
@end

@implementation CraftApp
- (BOOL)isInstaller { return [self.key isEqual:@"installer"]; }
- (NSString *)identifier {
  return self.isInstaller ? @"io.github.maltej.craft-installer" : [@"ai.storyteller." stringByAppendingString:self.key];
}
- (BOOL)updatable {
  if (self.isInstaller && !self.installed) return NO;
  return self.available && (!self.installed || [self.installed compare:self.available options:NSNumericSearch] == NSOrderedAscending);
}
@end

static NSArray<CraftApp *> *allApps(void) {
  NSArray *rows = @[
    @[ @"photocraft", @"PhotoCraft", L(@"Image editing", @"Bildbearbeitung") ],
    @[ @"designcraft", @"DesignCraft", L(@"Page layout", @"Layout und Satz") ],
    @[ @"pdfcraft", @"PdfCraft", L(@"Read and edit PDFs", @"PDFs lesen und bearbeiten") ],
    @[ @"vectorcraft", @"VectorCraft", L(@"Vector graphics", @"Vektorgrafik") ],
    @[ @"filmcraft", @"FilmCraft", L(@"Video editing", @"Videoschnitt") ],
    @[ @"installer", @"Craft Installer", L(@"A new version of this app", @"Eine neue Version dieses Programms") ],
  ];
  NSMutableArray *apps = [NSMutableArray array];
  for (NSArray *r in rows) {
    CraftApp *a = [CraftApp new];
    a.key = r[0]; a.name = r[1]; a.about = r[2];
    [apps addObject:a];
  }
  return apps;
}

// ---- engine (blocking; call it off the main thread) -------------------------------------------

typedef void (^Progress)(NSString *text, double fraction);   // fraction < 0: unknown

@interface Engine : NSObject <NSURLSessionDownloadDelegate>
@property(copy) Progress progress;
@end

@implementation Engine {
  dispatch_semaphore_t _done;
  NSURL *_target;
  NSError *_error;
}

- (NSString *)appsFolder {
  NSString *dir = NSProcessInfo.processInfo.environment[@"CRAFT_APPS_DIR"];
  if (dir) return dir;
  if ([NSFileManager.defaultManager isWritableFileAtPath:@"/Applications"]) return @"/Applications";
  return [NSHomeDirectory() stringByAppendingPathComponent:@"Applications"];
}

- (void)findInstalled:(CraftApp *)app {
  app.installed = app.installedPath = nil;
  if (app.isInstaller) {
    NSBundle *own = NSBundle.mainBundle;
    if (![own.bundleIdentifier isEqual:app.identifier]) return;
    app.installed = own.infoDictionary[@"CFBundleShortVersionString"];
    // macOS runs a freshly downloaded app from a read-only copy; the update then goes to the apps folder.
    BOOL inPlace = ![own.bundlePath containsString:@"/AppTranslocation/"] &&
        [NSFileManager.defaultManager isWritableFileAtPath:own.bundlePath.stringByDeletingLastPathComponent];
    app.installedPath = inPlace ? own.bundlePath : [self.appsFolder stringByAppendingPathComponent:@"Craft Installer.app"];
    return;
  }
  for (NSString *dir in @[ self.appsFolder, @"/Applications" ]) {
    if (NSProcessInfo.processInfo.environment[@"CRAFT_APPS_DIR"] && ![dir isEqual:self.appsFolder]) continue;
    NSString *path = [dir stringByAppendingPathComponent:[app.name stringByAppendingString:@".app"]];
    NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:[path stringByAppendingPathComponent:@"Contents/Info.plist"]];
    if ([info[@"CFBundleIdentifier"] isEqual:app.identifier]) {
      app.installed = info[@"CFBundleShortVersionString"];
      app.installedPath = path;
      return;
    }
  }
}

- (NSData *)fetch:(NSURL *)url error:(NSError **)error {
  NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url
                                                         cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                                                     timeoutInterval:30];
  __block NSData *result = nil;
  __block NSError *problem = nil;
  dispatch_semaphore_t done = dispatch_semaphore_create(0);
  [[NSURLSession.sharedSession dataTaskWithRequest:request
                                 completionHandler:^(NSData *data, NSURLResponse *response, NSError *e) {
    NSInteger status = [response isKindOfClass:NSHTTPURLResponse.class] ? ((NSHTTPURLResponse *)response).statusCode : 200;
    if (e) problem = e;
    else if (status == 403 || status == 429) problem = fail(L(@"GitHub allows no more requests right now. Try again in an hour.",
                                                              @"GitHub nimmt gerade keine weiteren Anfragen an. Versuche es in einer Stunde noch einmal."));
    else if (status != 200) problem = fail([NSString stringWithFormat:L(@"GitHub answered with error %ld.", @"GitHub hat mit Fehler %ld geantwortet."), (long)status]);
    else result = data;
    dispatch_semaphore_signal(done);
  }] resume];
  dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
  if (!result && error) *error = problem;
  return result;
}

- (BOOL)refresh:(NSArray<CraftApp *> *)apps error:(NSError **)error {
  for (CraftApp *app in apps) [self findInstalled:app];
  NSString *feed = NSProcessInfo.processInfo.environment[@"CRAFT_FEED_URL"]
      ?: [NSString stringWithFormat:@"https://api.github.com/repos/%@/releases?per_page=100", REPO];
  NSData *data = [self fetch:[NSURL URLWithString:feed] error:error];
  if (!data) return NO;
  NSArray *releases = [NSJSONSerialization JSONObjectWithData:data options:0 error:error];
  if (![releases isKindOfClass:NSArray.class]) {
    if (error && !*error) *error = fail(L(@"GitHub sent an unexpected answer.", @"GitHub hat eine unerwartete Antwort geschickt."));
    return NO;
  }
  for (CraftApp *app in apps) { app.available = nil; app.image = app.checksums = nil; }
  for (NSDictionary *release in releases) {
    if ([release[@"draft"] boolValue] || [release[@"prerelease"] boolValue]) continue;
    NSString *tag = release[@"tag_name"];
    for (CraftApp *app in apps) {
      NSString *prefix = [app.key stringByAppendingString:@"-v"];
      if (![tag hasPrefix:prefix]) continue;
      NSString *version = [tag substringFromIndex:prefix.length];
      if (app.available && [app.available compare:version options:NSNumericSearch] != NSOrderedAscending) continue;
      NSURL *image = nil, *sums = nil;
      for (NSDictionary *asset in release[@"assets"]) {
        NSURL *url = [NSURL URLWithString:asset[@"browser_download_url"]];
        if ([asset[@"name"] hasSuffix:app.isInstaller ? @".zip" : @".dmg"]) image = url;
        if ([asset[@"name"] hasSuffix:@"SHA256SUMS.txt"]) sums = url;
      }
      if (image && sums) { app.available = version; app.image = image; app.checksums = sums; }
    }
  }
  return YES;
}

// ---- download with progress

- (void)URLSession:(NSURLSession *)s downloadTask:(NSURLSessionDownloadTask *)t didWriteData:(int64_t)n
    totalBytesWritten:(int64_t)written totalBytesExpectedToWrite:(int64_t)total {
  NSString *size = [NSByteCountFormatter stringFromByteCount:written countStyle:NSByteCountFormatterCountStyleFile];
  self.progress([NSString stringWithFormat:L(@"Downloading… %@", @"Wird geladen … %@"), size], total > 0 ? (double)written / total : -1);
}
- (void)URLSession:(NSURLSession *)s downloadTask:(NSURLSessionDownloadTask *)t didFinishDownloadingToURL:(NSURL *)file {
  NSInteger status = [t.response isKindOfClass:NSHTTPURLResponse.class] ? ((NSHTTPURLResponse *)t.response).statusCode : 200;
  NSError *e = nil;
  if (status != 200) e = fail([NSString stringWithFormat:L(@"The download failed (error %ld).", @"Der Download ist fehlgeschlagen (Fehler %ld)."), (long)status]);
  else [NSFileManager.defaultManager moveItemAtURL:file toURL:_target error:&e];
  _error = e;
}
- (void)URLSession:(NSURLSession *)s task:(NSURLSessionTask *)t didCompleteWithError:(NSError *)e {
  if (e) _error = e;
  dispatch_semaphore_signal(_done);
}

- (BOOL)download:(NSURL *)url to:(NSURL *)target error:(NSError **)error {
  _done = dispatch_semaphore_create(0);
  _target = target;
  _error = nil;
  NSURLSession *session = [NSURLSession sessionWithConfiguration:NSURLSessionConfiguration.ephemeralSessionConfiguration
                                                        delegate:self delegateQueue:nil];
  [[session downloadTaskWithURL:url] resume];
  dispatch_semaphore_wait(_done, DISPATCH_TIME_FOREVER);
  [session finishTasksAndInvalidate];
  if (_error && error) *error = _error;
  return _error == nil;
}

static NSString *sha256(NSURL *file) {
  NSInputStream *in = [NSInputStream inputStreamWithURL:file];
  [in open];
  CC_SHA256_CTX ctx;
  CC_SHA256_Init(&ctx);
  NSMutableData *buffer = [NSMutableData dataWithLength:1 << 20];
  NSInteger n;
  while ((n = [in read:buffer.mutableBytes maxLength:buffer.length]) > 0) CC_SHA256_Update(&ctx, buffer.bytes, (CC_LONG)n);
  [in close];
  if (n < 0) return nil;
  unsigned char d[CC_SHA256_DIGEST_LENGTH];
  CC_SHA256_Final(d, &ctx);
  NSMutableString *hex = [NSMutableString string];
  for (int i = 0; i < CC_SHA256_DIGEST_LENGTH; i++) [hex appendFormat:@"%02x", d[i]];
  return hex;
}

static BOOL run(NSString *tool, NSArray<NSString *> *args) {
  NSTask *task = [NSTask new];
  task.executableURL = [NSURL fileURLWithPath:tool];
  task.arguments = args;
  task.standardOutput = task.standardError = NSFileHandle.fileHandleWithNullDevice;
  if (![task launchAndReturnError:nil]) return NO;
  [task waitUntilExit];
  return task.terminationStatus == 0;
}

// ---- install

- (BOOL)install:(CraftApp *)app error:(NSError **)error {
  NSFileManager *fm = NSFileManager.defaultManager;
  if (!app.image) { *error = fail(L(@"There is no release for this app yet.", @"Für diese App gibt es noch kein Release.")); return NO; }
  NSString *busy = [NSString stringWithFormat:L(@"%@ is open. Quit it and try again.", @"%@ ist geöffnet. Beende die App und versuche es noch einmal."), app.name];
  BOOL (^open)(void) = ^BOOL { return !app.isInstaller && [NSRunningApplication runningApplicationsWithBundleIdentifier:app.identifier].count; };
  if (open()) { *error = fail(busy); return NO; }

  NSURL *temp = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString]];
  NSString *mount = [temp.path stringByAppendingPathComponent:@"volume"];
  NSString *folder = app.installedPath.stringByDeletingLastPathComponent ?: self.appsFolder;
  NSString *staged = [folder stringByAppendingPathComponent:[NSString stringWithFormat:@".%@-%@.app", app.name, NSUUID.UUID.UUIDString]];
  if (![fm createDirectoryAtPath:mount withIntermediateDirectories:YES attributes:nil error:error]) return NO;
  if (![fm createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:error]) return NO;
  BOOL mounted = NO, ok = NO;
  do {
    NSURL *image = [temp URLByAppendingPathComponent:@"app.dmg"];
    self.progress(L(@"Downloading…", @"Wird geladen …"), -1);
    NSData *sums = [self fetch:app.checksums error:error];
    if (!sums || ![self download:app.image to:image error:error]) break;

    self.progress(L(@"Checking…", @"Wird geprüft …"), -1);
    NSString *hash = sha256(image), *expected = nil;
    NSString *list = [[NSString alloc] initWithData:sums encoding:NSUTF8StringEncoding];
    for (NSString *line in [list componentsSeparatedByString:@"\n"])
      if ([line hasSuffix:app.image.lastPathComponent]) expected = [line componentsSeparatedByString:@" "].firstObject;
    if (!hash || ![hash isEqual:expected]) {
      *error = fail(L(@"The downloaded file is damaged. Try again.", @"Die geladene Datei ist beschädigt. Versuche es noch einmal."));
      break;
    }

    self.progress(L(@"Installing…", @"Wird installiert …"), -1);
    BOOL unpacked;
    if (app.isInstaller) unpacked = run(@"/usr/bin/ditto", @[ @"-x", @"-k", image.path, mount ]);
    else unpacked = mounted = run(@"/usr/bin/hdiutil", @[ @"attach", @"-nobrowse", @"-readonly", @"-noautoopen", @"-mountpoint", mount, image.path ]);
    NSString *source = [mount stringByAppendingPathComponent:[app.name stringByAppendingString:@".app"]];
    // The disk image adds Finder information to every file, and codesign rejects an app that has it.
    if (!unpacked || !run(@"/usr/bin/ditto", @[ @"--norsrc", @"--noextattr", source, staged ])) {
      *error = fail(L(@"The app could not be copied.", @"Die App konnte nicht kopiert werden."));
      break;
    }
    NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:[staged stringByAppendingPathComponent:@"Contents/Info.plist"]];
    if (![info[@"CFBundleIdentifier"] isEqual:app.identifier] || !run(@"/usr/bin/codesign", @[ @"--verify", @"--strict", @"--deep", staged ])) {
      *error = fail(L(@"The app in the download is not intact.", @"Die App im Download ist nicht intakt."));
      break;
    }
    if (open()) { *error = fail(busy); break; }

    // The old version goes to the Trash; if the new one cannot take its place, it comes back.
    NSString *final = app.installedPath ?: [folder stringByAppendingPathComponent:[app.name stringByAppendingString:@".app"]];
    NSURL *trashed = nil;
    if ([fm fileExistsAtPath:final] && ![fm trashItemAtURL:[NSURL fileURLWithPath:final] resultingItemURL:&trashed error:error]) break;
    if (![fm moveItemAtPath:staged toPath:final error:error]) {
      if (trashed) [fm moveItemAtURL:trashed toURL:[NSURL fileURLWithPath:final] error:nil];
      break;
    }
    ok = YES;
  } while (0);
  if (mounted) run(@"/usr/bin/hdiutil", @[ @"detach", @"-force", mount ]);
  if ([fm fileExistsAtPath:staged]) [fm removeItemAtPath:staged error:nil];
  [fm removeItemAtURL:temp error:nil];
  if (!app.isInstaller) [self findInstalled:app];
  return ok;
}
@end

// ---- window -----------------------------------------------------------------------------------

@interface Card : NSView
@end
@implementation Card
- (void)drawRect:(NSRect)dirty {
  NSBezierPath *p = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(self.bounds, 0.5, 0.5) xRadius:12 yRadius:12];
  [NSColor.controlBackgroundColor setFill];
  [p fill];
  [NSColor.separatorColor setStroke];
  [p stroke];
}
@end

// Rounded button; `strong` fills it with the accent colour.
@interface Pill : NSButton
@property(nonatomic) BOOL strong;
@end
@implementation Pill
+ (Pill *)title:(NSString *)title target:(id)target action:(SEL)action {
  Pill *b = [Pill new];
  b.title = title;
  b.target = target;
  b.action = action;
  b.bordered = NO;
  b.font = [NSFont systemFontOfSize:13 weight:NSFontWeightMedium];
  return b;
}
- (void)setStrong:(BOOL)strong { _strong = strong; self.needsDisplay = YES; }
- (NSSize)intrinsicContentSize {
  return NSMakeSize(ceil([self.title sizeWithAttributes:@{NSFontAttributeName : self.font}].width) + 32, 30);
}
- (NSBezierPath *)shape { return [NSBezierPath bezierPathWithRoundedRect:self.bounds xRadius:NSHeight(self.bounds) / 2 yRadius:NSHeight(self.bounds) / 2]; }
- (void)drawFocusRingMask { [self.shape fill]; }
- (NSRect)focusRingMaskBounds { return self.bounds; }
- (void)drawRect:(NSRect)dirty {
  CGFloat alpha = self.enabled ? 1 : 0.45;
  NSColor *fill = self.strong ? NSColor.controlAccentColor : [NSColor.labelColor colorWithAlphaComponent:0.09];
  if (self.highlighted) fill = [fill blendedColorWithFraction:0.2 ofColor:NSColor.blackColor] ?: fill;
  [[fill colorWithAlphaComponent:fill.alphaComponent * alpha] setFill];
  [self.shape fill];
  NSColor *ink = [(self.strong ? NSColor.whiteColor : NSColor.labelColor) colorWithAlphaComponent:alpha];
  NSDictionary *style = @{NSFontAttributeName : self.font, NSForegroundColorAttributeName : ink};
  NSSize size = [self.title sizeWithAttributes:style];
  [self.title drawAtPoint:NSMakePoint((NSWidth(self.bounds) - size.width) / 2, (NSHeight(self.bounds) - size.height) / 2) withAttributes:style];
}
@end

@interface Row : NSObject
@property CraftApp *app;
@property NSTextField *status;
@property Pill *button;
@property NSProgressIndicator *bar;
@property BOOL installing;
@end
@implementation Row
@end

@interface Controller : NSObject <NSApplicationDelegate>
@end

@implementation Controller {
  NSWindow *_window;
  Engine *_engine;
  NSArray<Row *> *_rows;   // the apps
  Row *_own;               // this installer; its card only shows when there is a new version
  NSView *_ownCard, *_root;
  NSTextField *_state;
  Pill *_check, *_updateAll;
  dispatch_queue_t _queue;
  NSInteger _working;
  BOOL _checked;
}

static NSTextField *label(NSString *text, CGFloat size, NSFontWeight weight, NSColor *color) {
  NSTextField *t = [NSTextField labelWithString:text];
  t.font = [NSFont systemFontOfSize:size weight:weight];
  t.textColor = color;
  t.lineBreakMode = NSLineBreakByTruncatingTail;
  [t setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
  return t;
}

static void put(NSView *parent, NSArray<NSView *> *views, NSArray<NSLayoutConstraint *> *constraints) {
  for (NSView *v in views) { v.translatesAutoresizingMaskIntoConstraints = NO; [parent addSubview:v]; }
  [NSLayoutConstraint activateConstraints:constraints];
}

- (NSView *)cardFor:(Row *)row {
  Card *card = [Card new];
  NSImageView *icon = [NSImageView imageViewWithImage:tile(row.app.key, 52, 0)];
  icon.accessibilityElement = NO;
  NSTextField *name = label(row.app.name, 15, NSFontWeightSemibold, NSColor.labelColor);
  NSTextField *about = label(row.app.about, 12, NSFontWeightRegular, NSColor.secondaryLabelColor);
  row.status = label(@"", 11, NSFontWeightRegular, NSColor.secondaryLabelColor);
  row.bar = [NSProgressIndicator new];
  row.bar.style = NSProgressIndicatorStyleBar;
  row.bar.controlSize = NSControlSizeSmall;
  row.bar.maxValue = 1;
  row.bar.hidden = YES;
  row.button = [Pill title:@"" target:self action:@selector(act:)];
  put(card, @[ icon, name, about, row.status, row.bar, row.button ], @[]);
  [NSLayoutConstraint activateConstraints:@[
    [card.heightAnchor constraintEqualToConstant:86],
    [icon.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:16],
    [icon.centerYAnchor constraintEqualToAnchor:card.centerYAnchor],
    [icon.widthAnchor constraintEqualToConstant:52], [icon.heightAnchor constraintEqualToConstant:52],
    [name.leadingAnchor constraintEqualToAnchor:icon.trailingAnchor constant:14],
    [name.topAnchor constraintEqualToAnchor:card.topAnchor constant:15],
    [name.trailingAnchor constraintLessThanOrEqualToAnchor:row.button.leadingAnchor constant:-14],
    [about.leadingAnchor constraintEqualToAnchor:name.leadingAnchor],
    [about.topAnchor constraintEqualToAnchor:name.bottomAnchor constant:1],
    [about.trailingAnchor constraintLessThanOrEqualToAnchor:row.button.leadingAnchor constant:-14],
    [row.status.leadingAnchor constraintEqualToAnchor:name.leadingAnchor],
    [row.status.topAnchor constraintEqualToAnchor:about.bottomAnchor constant:4],
    [row.status.trailingAnchor constraintLessThanOrEqualToAnchor:row.button.leadingAnchor constant:-14],
    [row.bar.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-16],
    [row.bar.centerYAnchor constraintEqualToAnchor:card.centerYAnchor],
    [row.bar.widthAnchor constraintEqualToConstant:130],
    [row.button.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-16],
    [row.button.centerYAnchor constraintEqualToAnchor:card.centerYAnchor],
    [row.button.widthAnchor constraintGreaterThanOrEqualToConstant:130],
  ]];
  return card;
}

- (void)applicationDidFinishLaunching:(NSNotification *)n {
  _engine = [Engine new];
  _queue = dispatch_queue_create("installer", DISPATCH_QUEUE_SERIAL);
  NSMenu *bar = [NSMenu new], *menu = [NSMenu new];
  [menu addItemWithTitle:L(@"Check for Updates", @"Nach Updates suchen") action:@selector(refresh:) keyEquivalent:@"r"];
  [menu addItem:NSMenuItem.separatorItem];
  [menu addItemWithTitle:L(@"Quit Craft Installer", @"Craft Installer beenden") action:@selector(terminate:) keyEquivalent:@"q"];
  [bar addItem:[NSMenuItem new]];
  bar.itemArray.firstObject.submenu = menu;
  NSApp.mainMenu = bar;

  // No NSVisualEffectView here: Catalina draws labels and buttons inside one as see-through boxes.
  NSView *root = [NSView new];
  NSTextField *title = label(L(@"Craft Apps", @"Craft-Apps"), 24, NSFontWeightBold, NSColor.labelColor);
  _state = label(@"", 12, NSFontWeightRegular, NSColor.secondaryLabelColor);
  _state.selectable = YES;
  _check = [Pill title:L(@"Check for Updates", @"Nach Updates suchen") target:self action:@selector(refresh:)];
  _updateAll = [Pill title:L(@"Update All", @"Alle aktualisieren") target:self action:@selector(updateAll:)];
  _updateAll.strong = YES;
  _updateAll.hidden = YES;
  NSStackView *buttons = [NSStackView stackViewWithViews:@[ _updateAll, _check ]];
  NSMutableArray *rows = [NSMutableArray array], *cards = [NSMutableArray array];
  for (CraftApp *app in allApps()) {
    Row *row = [Row new];
    row.app = app;
    NSView *card = [self cardFor:row];
    if (app.isInstaller) {
      _own = row;
      _ownCard = card;
      card.hidden = YES;
      [cards insertObject:card atIndex:0];
    } else {
      [rows addObject:row];
      [cards addObject:card];
    }
  }
  _root = root;
  _rows = rows;
  NSStackView *list = [NSStackView stackViewWithViews:cards];
  list.orientation = NSUserInterfaceLayoutOrientationVertical;
  list.spacing = 10;
  put(root, @[ title, _state, buttons, list ], @[]);
  [NSLayoutConstraint activateConstraints:@[
    [root.widthAnchor constraintEqualToConstant:600],
    [title.topAnchor constraintEqualToAnchor:root.topAnchor constant:40],
    [title.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:26],
    [title.trailingAnchor constraintLessThanOrEqualToAnchor:buttons.leadingAnchor constant:-12],
    [buttons.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-24],
    [buttons.centerYAnchor constraintEqualToAnchor:title.centerYAnchor],
    [_state.topAnchor constraintEqualToAnchor:title.bottomAnchor constant:4],
    [_state.leadingAnchor constraintEqualToAnchor:title.leadingAnchor],
    [_state.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-24],
    [list.topAnchor constraintEqualToAnchor:_state.bottomAnchor constant:18],
    [list.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:24],
    [list.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-24],
    [list.bottomAnchor constraintEqualToAnchor:root.bottomAnchor constant:-24],
  ]];
  for (NSView *card in cards) [card.widthAnchor constraintEqualToAnchor:list.widthAnchor].active = YES;

  _window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 600, 500)
                                        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskFullSizeContentView
                                          backing:NSBackingStoreBuffered defer:NO];
  _window.title = @"Craft Installer";
  _window.titleVisibility = NSWindowTitleHidden;
  _window.titlebarAppearsTransparent = YES;
  _window.movableByWindowBackground = YES;
  _window.releasedWhenClosed = NO;
  _window.contentView = root;
  [_window setContentSize:root.fittingSize];
  [_window center];
  [_window makeKeyAndOrderFront:nil];
  [NSApp activateIgnoringOtherApps:YES];
  [self refresh:nil];
}

- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)a { return YES; }

- (NSApplicationTerminateReply)applicationShouldTerminate:(NSApplication *)a {
  for (Row *row in [_rows arrayByAddingObject:_own]) {
    if (!row.installing) continue;
    NSAlert *alert = [NSAlert new];
    alert.messageText = L(@"An installation is still running.", @"Es läuft noch eine Installation.");
    alert.informativeText = L(@"Wait until it is finished, then quit.", @"Warte, bis sie fertig ist, und beende dann.");
    [_window makeKeyAndOrderFront:nil];
    [alert runModal];
    return NSTerminateCancel;
  }
  return NSTerminateNow;
}

- (void)show {
  NSInteger updates = 0;
  BOOL hideOwn = !_own.app.updatable;
  if (_ownCard.hidden != hideOwn) {
    _ownCard.hidden = hideOwn;
    NSRect frame = [_window frameRectForContentRect:NSMakeRect(0, 0, _root.fittingSize.width, _root.fittingSize.height)];
    frame.origin = NSMakePoint(NSMinX(_window.frame), NSMaxY(_window.frame) - NSHeight(frame));   // keep the top edge
    [_window setFrame:frame display:YES];
  }
  for (Row *row in [_rows arrayByAddingObject:_own]) {
    CraftApp *app = row.app;
    if (row.installing) continue;
    BOOL update = app.installed && app.updatable;
    if (row != _own) updates += update;
    row.status.textColor = update ? NSColor.controlAccentColor : NSColor.secondaryLabelColor;
    if (update) row.status.stringValue = [NSString stringWithFormat:L(@"Update: %@ → %@", @"Update: %@ → %@"), app.installed, app.available];
    else if (app.installed) row.status.stringValue = [NSString stringWithFormat:L(@"Version %@ installed", @"Version %@ installiert"), app.installed];
    else if (app.available) row.status.stringValue = [NSString stringWithFormat:L(@"Version %@ available", @"Version %@ verfügbar"), app.available];
    else row.status.stringValue = _checked ? L(@"Not available yet", @"Noch nicht verfügbar") : L(@"Not installed", @"Nicht installiert");
    row.status.toolTip = nil;
    row.button.title = update ? L(@"Update", @"Aktualisieren") : app.installed ? L(@"Open", @"Öffnen") : L(@"Install", @"Installieren");
    row.button.strong = app.updatable;
    row.button.hidden = !app.installed && !app.available;   // nothing to install or open
    row.status.superview.needsDisplay = YES;
    row.button.enabled = row == _own ? _working == 0 : (app.installed || app.available) && !_own.installing;
    [row.button invalidateIntrinsicContentSize];
    row.button.accessibilityLabel = [NSString stringWithFormat:@"%@ %@", row.button.title, app.name];
  }
  _updateAll.hidden = updates < 2;
  _updateAll.enabled = !_own.installing;
  _check.enabled = _working == 0;
}

- (void)refresh:(id)sender {
  if (_working) return;
  _state.stringValue = L(@"Looking for new versions…", @"Suche nach neuen Versionen …");
  NSMutableArray *apps = [NSMutableArray array];
  for (Row *row in [_rows arrayByAddingObject:_own]) { [_engine findInstalled:row.app]; [apps addObject:row.app]; }
  _working++;
  [self show];
  for (Row *row in _rows) row.button.enabled = NO;
  dispatch_async(_queue, ^{
    NSError *error = nil;
    BOOL ok = [self->_engine refresh:apps error:&error];
    dispatch_async(dispatch_get_main_queue(), ^{
      self->_working--;
      if (ok) self->_checked = YES;
      NSString *time = [NSDateFormatter localizedStringFromDate:NSDate.date dateStyle:NSDateFormatterNoStyle timeStyle:NSDateFormatterShortStyle];
      if (!ok) self->_state.stringValue = [NSString stringWithFormat:L(@"Could not check: %@", @"Suche fehlgeschlagen: %@"), error.localizedDescription];
      else self->_state.stringValue = [NSString stringWithFormat:L(@"For macOS Catalina · Last checked %@", @"Für macOS Catalina · Zuletzt geprüft um %@"), time];
      self->_state.toolTip = self->_state.stringValue;
      [self show];
    });
  });
}

- (void)act:(NSButton *)sender {
  if (sender == _own.button) { [self install:_own]; return; }
  for (Row *row in _rows) {
    if (row.button != sender) continue;
    if (row.app.updatable) [self install:row];
    else if (row.app.installedPath) [NSWorkspace.sharedWorkspace openURL:[NSURL fileURLWithPath:row.app.installedPath]];
  }
}

// The new version is in place: start it as soon as this process has ended.
- (void)relaunch {
  NSTask *task = [NSTask new];
  task.executableURL = [NSURL fileURLWithPath:@"/bin/sh"];
  task.arguments = @[ @"-c", @"while kill -0 \"$1\" 2>/dev/null; do sleep 0.2; done; exec /usr/bin/open \"$2\"", @"relaunch",
                      @(NSProcessInfo.processInfo.processIdentifier).stringValue, _own.app.installedPath ];
  [task launchAndReturnError:nil];
  [NSApp terminate:nil];
}

- (void)updateAll:(id)sender {
  for (Row *row in _rows) if (row.app.installed && row.app.updatable && !row.installing) [self install:row];
}

- (void)install:(Row *)row {
  _working++;
  row.installing = YES;
  row.button.hidden = YES;
  row.bar.hidden = NO;
  row.bar.indeterminate = YES;
  [row.bar startAnimation:nil];
  row.status.textColor = NSColor.secondaryLabelColor;
  row.status.stringValue = L(@"Waiting…", @"Wartet …");
  [self show];
  dispatch_async(_queue, ^{
    self->_engine.progress = ^(NSString *text, double fraction) {
      dispatch_async(dispatch_get_main_queue(), ^{
        row.status.stringValue = text;
        row.status.superview.needsDisplay = YES;
        row.bar.indeterminate = fraction < 0;
        if (fraction >= 0) row.bar.doubleValue = fraction;
        else [row.bar startAnimation:nil];
      });
    };
    NSError *error = nil;
    BOOL ok = [self->_engine install:row.app error:&error];
    dispatch_async(dispatch_get_main_queue(), ^{
      self->_working--;
      row.installing = NO;
      [row.bar stopAnimation:nil];
      row.bar.hidden = YES;
      row.button.hidden = NO;
      if (ok && row == self->_own) { [self relaunch]; return; }
      [self show];
      if (!ok) {
        row.status.stringValue = row.status.toolTip = error.localizedDescription;
        row.status.textColor = NSColor.systemRedColor;
      }
    });
  });
}
@end

// ---- start ------------------------------------------------------------------------------------

static int commandLine(NSArray<NSString *> *args) {
  Engine *engine = [Engine new];
  engine.progress = ^(NSString *text, double fraction) { if (fraction < 0) printf("%s\n", text.UTF8String); };
  NSArray<CraftApp *> *apps = allApps();
  NSError *error = nil;
  if (![engine refresh:apps error:&error]) { fprintf(stderr, "%s\n", error.localizedDescription.UTF8String); return 1; }
  if ([args[1] isEqual:@"--list"]) {
    for (CraftApp *a in apps)
      printf("%s installed=%s available=%s update=%d\n", a.key.UTF8String, (a.installed ?: @"-").UTF8String, (a.available ?: @"-").UTF8String, a.updatable);
    return 0;
  }
  for (CraftApp *a in apps) {
    if (args.count < 3 || ![a.key isEqual:args[2]]) continue;
    if (![engine install:a error:&error]) { fprintf(stderr, "%s\n", error.localizedDescription.UTF8String); return 1; }
    printf("%s %s: %s\n", a.key.UTF8String, a.installed.UTF8String, a.installedPath.UTF8String);
    return 0;
  }
  fprintf(stderr, "usage: --list | --install <app>\n");
  return 2;
}

int main(void) {
  @autoreleasepool {
    NSArray<NSString *> *args = NSProcessInfo.processInfo.arguments;
    if (args.count > 1 && ([args[1] isEqual:@"--list"] || [args[1] isEqual:@"--install"])) return commandLine(args);
    NSApplication *app = NSApplication.sharedApplication;
    app.activationPolicy = NSApplicationActivationPolicyRegular;
    static Controller *controller;
    controller = [Controller new];
    app.delegate = controller;
    [app run];
  }
  return 0;
}
