// Build step: writes the installer's icon set.   usage: icon <folder.iconset>
#import "art.h"
int main(int argc, char **argv) {
  @autoreleasepool {
    if (argc < 2) return 2;
    for (NSNumber *n in @[ @16, @32, @128, @256, @512 ]) {
      for (int scale = 1; scale <= 2; scale++) {
        NSInteger px = n.integerValue * scale;
        NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:px pixelsHigh:px bitsPerSample:8
            samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
        [NSGraphicsContext saveGraphicsState];
        NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
        [tile(@"installer", px, px * 0.08) drawInRect:NSMakeRect(0, 0, px, px)];
        [NSGraphicsContext restoreGraphicsState];
        NSString *file = [NSString stringWithFormat:@"%s/icon_%@x%@%s.png", argv[1], n, n, scale == 2 ? "@2x" : ""];
        if (![[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:file atomically:YES]) return 1;
      }
    }
  }
  return 0;
}
