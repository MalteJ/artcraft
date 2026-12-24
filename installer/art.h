// The installer's own icons, drawn in code (Catalina has no SF Symbols).
#import <AppKit/AppKit.h>

static NSColor *rgb(int hex) {
  return [NSColor colorWithSRGBRed:(hex >> 16 & 255) / 255.0 green:(hex >> 8 & 255) / 255.0 blue:(hex & 255) / 255.0 alpha:1];
}
static NSBezierPath *line(CGFloat width) {
  NSBezierPath *p = [NSBezierPath bezierPath];
  p.lineWidth = width;
  p.lineCapStyle = NSLineCapStyleRound;
  p.lineJoinStyle = NSLineJoinStyleRound;
  return p;
}
static void box(CGFloat x, CGFloat y, CGFloat w, CGFloat h, CGFloat r) {
  [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(x, y, w, h) xRadius:r yRadius:r] fill];
}

// Draws on a 100 x 100 canvas, y pointing up.
static void drawGlyph(NSString *key, NSColor *ground) {
  [NSColor.whiteColor set];
  if ([key isEqual:@"photocraft"]) {   // sun over hills
    [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(60, 58, 17, 17)] fill];
    NSBezierPath *p = line(6);
    [p moveToPoint:NSMakePoint(22, 28)];
    [p lineToPoint:NSMakePoint(42, 58)];
    [p lineToPoint:NSMakePoint(55, 39)];
    [p lineToPoint:NSMakePoint(63, 48)];
    [p lineToPoint:NSMakePoint(78, 28)];
    [p closePath];
    [p fill];
    [p stroke];
  } else if ([key isEqual:@"designcraft"]) {   // headline, picture and text columns
    box(23, 66, 54, 10, 3);
    box(23, 25, 25, 34, 4);
    for (int i = 0; i < 4; i++) box(54, 53 - i * 9.4, i == 3 ? 15 : 23, 5.5, 2.75);
  } else if ([key isEqual:@"pdfcraft"]) {   // page with a folded corner
    NSBezierPath *p = line(4);
    [p moveToPoint:NSMakePoint(30, 23)];
    [p lineToPoint:NSMakePoint(30, 77)];
    [p lineToPoint:NSMakePoint(56, 77)];
    [p lineToPoint:NSMakePoint(71, 62)];
    [p lineToPoint:NSMakePoint(71, 23)];
    [p closePath];
    [p fill];
    [p stroke];
    [ground set];
    NSBezierPath *fold = line(4);
    [fold moveToPoint:NSMakePoint(55, 76)];
    [fold lineToPoint:NSMakePoint(55, 61)];
    [fold lineToPoint:NSMakePoint(70, 61)];
    [fold stroke];
    for (int i = 0; i < 3; i++) box(38, 48 - i * 9, i == 2 ? 15 : 25, 4.5, 2.25);
  } else if ([key isEqual:@"vectorcraft"]) {   // curve with handles
    NSBezierPath *p = line(6);
    [p moveToPoint:NSMakePoint(25, 31)];
    [p curveToPoint:NSMakePoint(75, 31) controlPoint1:NSMakePoint(30, 78) controlPoint2:NSMakePoint(70, 78)];
    [p stroke];
    NSBezierPath *h = line(3);
    [h moveToPoint:NSMakePoint(27, 66)];
    [h lineToPoint:NSMakePoint(73, 66)];
    [h stroke];
    box(43, 59, 14, 14, 3);
    box(18, 24, 14, 14, 3);
    box(68, 24, 14, 14, 3);
    [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(20, 61, 10, 10)] fill];
    [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(70, 61, 10, 10)] fill];
  } else if ([key isEqual:@"filmcraft"]) {   // clips on a timeline with the playhead
    box(20, 58, 34, 14, 4);
    box(59, 58, 21, 14, 4);
    box(20, 38, 20, 14, 4);
    box(45, 38, 35, 14, 4);
    [ground set];
    box(61, 22, 9, 58, 4.5);
    [NSColor.whiteColor set];
    box(63.5, 22, 4, 54, 2);
    NSBezierPath *head = line(3);
    [head moveToPoint:NSMakePoint(58, 82)];
    [head lineToPoint:NSMakePoint(73, 82)];
    [head lineToPoint:NSMakePoint(65.5, 73)];
    [head closePath];
    [head fill];
    [head stroke];
  } else {   // the installer: arrow into a tray
    NSBezierPath *p = line(8);
    [p moveToPoint:NSMakePoint(50, 77)];
    [p lineToPoint:NSMakePoint(50, 42)];
    [p moveToPoint:NSMakePoint(35, 55)];
    [p lineToPoint:NSMakePoint(50, 40)];
    [p lineToPoint:NSMakePoint(65, 55)];
    [p moveToPoint:NSMakePoint(25, 39)];
    [p lineToPoint:NSMakePoint(25, 26)];
    [p lineToPoint:NSMakePoint(75, 26)];
    [p lineToPoint:NSMakePoint(75, 39)];
    [p stroke];
  }
}

static NSImage *tile(NSString *key, CGFloat size, CGFloat margin) {
  NSDictionary *colors = @{
    @"photocraft" : @[ rgb(0x2FA8A0), rgb(0x14645F) ], @"designcraft" : @[ rgb(0xE0709A), rgb(0x9C2F5E) ],
    @"filmcraft" : @[ rgb(0xB074D8), rgb(0x623090) ],
    @"pdfcraft" : @[ rgb(0xE98A4B), rgb(0xB34A1C) ], @"vectorcraft" : @[ rgb(0x7C86E8), rgb(0x4048A8) ],
  };
  NSArray<NSColor *> *c = colors[key] ?: @[ rgb(0x4A5A78), rgb(0x1E2638) ];
  return [NSImage imageWithSize:NSMakeSize(size, size) flipped:NO drawingHandler:^BOOL(NSRect r) {
    CGFloat side = r.size.width - 2 * margin;
    NSBezierPath *shape = [NSBezierPath bezierPathWithRoundedRect:NSMakeRect(margin, margin, side, side) xRadius:side * 0.23 yRadius:side * 0.23];
    [[[NSGradient alloc] initWithStartingColor:c[0] endingColor:c[1]] drawInBezierPath:shape angle:-90];
    NSAffineTransform *t = [NSAffineTransform transform];
    [t translateXBy:margin yBy:margin];
    [t scaleBy:side / 100];
    [t concat];
    drawGlyph(key, c[1]);
    return YES;
  }];
}
