#import <Foundation/Foundation.h>
#import <ImageIO/ImageIO.h>
#import <CoreGraphics/CoreGraphics.h>
#include <stdint.h>
#include <stdlib.h>

int asciyer_decode_imageio(
    const uint8_t *data,
    size_t len,
    uint32_t *out_w,
    uint32_t *out_h,
    uint8_t **out_rgba
) {
    @autoreleasepool {
        if (!data || len == 0 || !out_w || !out_h || !out_rgba) {
            return -1;
        }
        CFDataRef cf_data = CFDataCreateWithBytesNoCopy(
            kCFAllocatorDefault,
            data,
            (CFIndex)len,
            kCFAllocatorNull
        );
        if (!cf_data) return -1;

        CGImageSourceRef src = CGImageSourceCreateWithData(cf_data, NULL);
        CFRelease(cf_data);
        if (!src) return -2;

        CGImageRef img = CGImageSourceCreateImageAtIndex(src, 0, NULL);
        CFRelease(src);
        if (!img) return -3;

        size_t width = CGImageGetWidth(img);
        size_t height = CGImageGetHeight(img);
        if (width == 0 || height == 0) {
            CGImageRelease(img);
            return -4;
        }

        size_t buf_size = width * height * 4;
        uint8_t *rgba = (uint8_t *)calloc(1, buf_size);
        if (!rgba) {
            CGImageRelease(img);
            return -5;
        }

        CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
        CGContextRef ctx = CGBitmapContextCreate(
            rgba,
            width,
            height,
            8,
            width * 4,
            cs,
            kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big
        );
        CGColorSpaceRelease(cs);

        if (!ctx) {
            free(rgba);
            CGImageRelease(img);
            return -6;
        }

        CGContextDrawImage(ctx, CGRectMake(0, 0, (CGFloat)width, (CGFloat)height), img);
        CGContextRelease(ctx);
        CGImageRelease(img);

        // Un-premultiply alpha so downstream blending behaves uniformly
        for (size_t i = 0; i < width * height; i++) {
            uint8_t a = rgba[i * 4 + 3];
            if (a > 0 && a < 255) {
                rgba[i * 4 + 0] = (uint8_t)((uint32_t)rgba[i * 4 + 0] * 255 / a);
                rgba[i * 4 + 1] = (uint8_t)((uint32_t)rgba[i * 4 + 1] * 255 / a);
                rgba[i * 4 + 2] = (uint8_t)((uint32_t)rgba[i * 4 + 2] * 255 / a);
            }
        }

        *out_w = (uint32_t)width;
        *out_h = (uint32_t)height;
        *out_rgba = rgba;
        return 0;
    }
}

void asciyer_free_imageio(uint8_t *ptr) {
    free(ptr);
}
