// Author: Yousef Alami - https://github.com/yousefalami
#import "Update.h"
#import <Cocoa/Cocoa.h>
#import <CommonCrypto/CommonDigest.h>
#import <Security/Security.h>

NSString *const VQProjectPage = @"https://github.com/yousefalami/Soragh", *const VQAuthorPage = @"https://github.com/yousefalami";

// The tests build with a server and a key of their own.
#ifndef UPDATE_BASE
#define UPDATE_BASE @"https://github.com/yousefalami/Soragh/releases"
#endif
#ifndef UPDATE_KEY
#include "release/key.h"   // the public half; the private one is in the author's keychain
#endif
enum { MOST = 500 << 20 };   // bytes a release may have

// {"payload": base64 of the JSON that was signed, "signature": base64, ECDSA P-256 with SHA-256}
NSDictionary *VQUpdateRead(NSData *file) {
    NSDictionary *outer = file ? [NSJSONSerialization JSONObjectWithData:file options:0 error:NULL] : nil;
    if (![outer isKindOfClass:[NSDictionary class]]) return nil;
    NSString *p = outer[@"payload"], *s = outer[@"signature"];
    if (![p isKindOfClass:[NSString class]] || ![s isKindOfClass:[NSString class]]) return nil;
    NSData *payload = [[NSData alloc] initWithBase64EncodedString:p options:0], *signature = [[NSData alloc] initWithBase64EncodedString:s options:0];
    NSData *key = [[NSData alloc] initWithBase64EncodedString:UPDATE_KEY options:0];
    if (!payload.length || !signature.length || !key.length) return nil;
    NSDictionary *kind = @{ (__bridge id)kSecAttrKeyType : (__bridge id)kSecAttrKeyTypeECSECPrimeRandom, (__bridge id)kSecAttrKeyClass : (__bridge id)kSecAttrKeyClassPublic };
    SecKeyRef k = SecKeyCreateWithData((__bridge CFDataRef)key, (__bridge CFDictionaryRef)kind, NULL);
    BOOL good = k && SecKeyVerifySignature(k, kSecKeyAlgorithmECDSASignatureMessageX962SHA256, (__bridge CFDataRef)payload, (__bridge CFDataRef)signature, NULL);
    if (k) CFRelease(k);
    NSDictionary *r = good ? [NSJSONSerialization JSONObjectWithData:payload options:0 error:NULL] : nil;
    if (![r isKindOfClass:[NSDictionary class]]) return nil;
    for (NSString *n in @[ @"build", @"size" ]) if (![r[n] isKindOfClass:[NSNumber class]]) return nil;
    for (NSString *n in @[ @"version", @"sha256", @"minimum", @"notes" ]) if (![r[n] isKindOfClass:[NSString class]]) return nil;
    NSCharacterSet *other = [NSCharacterSet characterSetWithCharactersInString:@"0123456789."].invertedSet;   // the version becomes part of an address
    if (![r[@"version"] length] || [r[@"version"] rangeOfCharacterFromSet:other].length) return nil;
    return [r[@"size"] longLongValue] > 0 && [r[@"size"] longLongValue] < MOST ? r : nil;
}

static BOOL RunsHere(NSDictionary *release) {
    NSArray<NSString *> *v = [release[@"minimum"] componentsSeparatedByString:@"."];
    NSOperatingSystemVersion need = { v[0].integerValue, v.count > 1 ? v[1].integerValue : 0, 0 };
    return [[NSProcessInfo processInfo] isOperatingSystemAtLeastVersion:need];
}
static long long OwnBuild(void) { return [[NSBundle mainBundle].infoDictionary[@"CFBundleVersion"] longLongValue]; }

#pragma mark - Installing

static BOOL Run(NSString *tool, NSArray<NSString *> *arguments) {
    NSTask *t = [[NSTask alloc] init];
    t.executableURL = [NSURL fileURLWithPath:tool];
    t.arguments = arguments;
    t.standardInput = t.standardOutput = t.standardError = [NSFileHandle fileHandleWithNullDevice];
    if (![t launchAndReturnError:NULL]) return NO;
    [t waitUntilExit];
    return t.terminationReason == NSTaskTerminationReasonExit && t.terminationStatus == 0;
}

static NSString *Hash(NSURL *file) {
    NSData *d = [NSData dataWithContentsOfURL:file options:NSDataReadingMappedIfSafe error:NULL];
    if (!d) return nil;
    unsigned char h[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(d.bytes, (CC_LONG)d.length, h);
    NSMutableString *s = [NSMutableString string];
    for (int i = 0; i < CC_SHA256_DIGEST_LENGTH; i++) [s appendFormat:@"%02x", h[i]];
    return s;
}

static BOOL Whole(NSURL *app) {   // nothing missing or changed since it was signed
    SecStaticCodeRef code = NULL;
    if (SecStaticCodeCreateWithPath((__bridge CFURLRef)app, kSecCSDefaultFlags, &code)) return NO;
    OSStatus s = SecStaticCodeCheckValidity(code, kSecCSStrictValidate | kSecCSCheckAllArchitectures | kSecCSCheckNestedCode, NULL);
    CFRelease(code);
    return s == errSecSuccess;
}

BOOL VQUpdateInstall(NSURL *zip, NSDictionary *release, NSURL *app, NSString **problem) {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *damaged = @"The download is damaged. Nothing was changed.", *blocked = @"Soragh can't replace itself where it is now. Move it to the Applications folder, open it there and try again.";
    *problem = damaged;
    if ([[fm attributesOfItemAtPath:zip.path error:NULL] fileSize] != [release[@"size"] unsignedLongLongValue] || ![Hash(zip) isEqual:release[@"sha256"]]) return NO;
    *problem = blocked;
    // Opened straight from the downloads, macOS runs a copy in a read-only place.
    if ([app.path containsString:@"/AppTranslocation/"] || ![fm isWritableFileAtPath:app.path.stringByDeletingLastPathComponent]) return NO;
    NSURL *place = [fm URLForDirectory:NSItemReplacementDirectory inDomain:NSUserDomainMask appropriateForURL:app create:YES error:NULL];
    if (!place) return NO;
    BOOL done = NO;
    NSURL *fresh = [place URLByAppendingPathComponent:@"new/Soragh.app"];
    if (Run(@"/usr/bin/ditto", @[ @"-x", @"-k", zip.path, [place URLByAppendingPathComponent:@"new"].path ])) {
        NSDictionary *info = [NSDictionary dictionaryWithContentsOfURL:[fresh URLByAppendingPathComponent:@"Contents/Info.plist"]];
        NSString *program = [fresh URLByAppendingPathComponent:@"Contents/MacOS/Soragh"].path;
        if (![info[@"CFBundleIdentifier"] isEqual:[NSBundle mainBundle].bundleIdentifier] || ![info[@"CFBundleVersion"] isEqual:[release[@"build"] stringValue]] || !Whole(fresh))
            *problem = damaged;
        else if (!Run(program, @[ @"--version" ])) *problem = @"The new version doesn't start on this Mac. Nothing was changed.";
        else done = [fm replaceItemAtURL:app withItemAtURL:fresh backupItemName:nil options:NSFileManagerItemReplacementUsingNewMetadataOnly resultingItemURL:NULL error:NULL];
    } else *problem = damaged;
    [fm removeItemAtURL:place error:NULL];
    if (done) *problem = nil;
    return done;
}

#pragma mark - Asking and downloading (main thread)

static BOOL busy, installed;

static NSModalResponse Say(NSString *title, NSString *text, NSArray<NSString *> *buttons) {
    NSAlert *a = [[NSAlert alloc] init];
    a.messageText = title;
    a.informativeText = text ?: @"";
    for (NSString *b in buttons) [a addButtonWithTitle:b];
    return [a runModal];
}
static void Failed(NSString *why) {
    busy = NO;
    if (Say(@"Soragh was not updated", why, @[ @"OK", @"Open Download Page" ]) == NSAlertSecondButtonReturn)
        [[NSWorkspace sharedWorkspace] openURL:[NSURL URLWithString:[VQProjectPage stringByAppendingString:@"/releases/latest"]]];
}

static NSURLSession *Session(void) {
    static NSURLSession *s;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSURLSessionConfiguration *c = [NSURLSessionConfiguration ephemeralSessionConfiguration];   // no cookies, nothing kept
        c.timeoutIntervalForRequest = 30;
        c.HTTPAdditionalHeaders = @{ @"User-Agent" : @"Soragh" };
        s = [NSURLSession sessionWithConfiguration:c];
    });
    return s;
}

static void Finish(NSDictionary *release) {
    busy = NO;
    installed = YES;
    // Quitting asks about highlights that are not saved. Whoever cancels keeps the old version open until the next start.
    if (Say([NSString stringWithFormat:@"Soragh %@ is installed", release[@"version"]], @"It starts when Soragh is opened again.", @[ @"Restart Now", @"Later" ]) == NSAlertFirstButtonReturn)
        [NSApp terminate:nil];   // comes back only if the reader cancelled
    installed = NO;
}

static void Download(NSDictionary *release) {
    NSString *v = release[@"version"];
    NSURL *u = [NSURL URLWithString:[NSString stringWithFormat:@"%@/download/v%@/Soragh-%@.zip", UPDATE_BASE, v, v]];
    [[Session() downloadTaskWithURL:u completionHandler:^(NSURL *file, NSURLResponse *r, NSError *e) {
        // The file is gone when this block ends, so the work is done here, off the main thread.
        NSString *problem = e.localizedDescription ?: @"The download is not there.";
        BOOL ok = file && [(NSHTTPURLResponse *)r statusCode] == 200 && VQUpdateInstall(file, release, [NSBundle mainBundle].bundleURL, &problem);
        dispatch_async(dispatch_get_main_queue(), ^{ if (ok) Finish(release); else Failed(problem); });
    }] resume];
}

static void Check(BOOL asked) {
    if (busy) return;
    busy = YES;
    [[NSUserDefaults standardUserDefaults] setObject:[NSDate date] forKey:@"UpdateChecked"];
    NSURL *u = [NSURL URLWithString:[UPDATE_BASE stringByAppendingString:@"/latest/download/update.json"]];
    [[Session() dataTaskWithURL:u completionHandler:^(NSData *d, NSURLResponse *r, NSError *e) {
        NSInteger status = [(NSHTTPURLResponse *)r statusCode];
        NSDictionary *release = status == 200 ? VQUpdateRead(d) : nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            BOOL newer = release && [release[@"build"] longLongValue] > OwnBuild();
            if (newer && RunsHere(release)) {
                NSString *text = [NSString stringWithFormat:@"%@\n\nSoragh downloads %.0f MB and replaces itself. Your books, highlights and recognized text stay.", release[@"notes"], [release[@"size"] doubleValue] / 1e6];
                if (Say([NSString stringWithFormat:@"Soragh %@ is out", release[@"version"]], text, @[ @"Update", @"Later" ]) == NSAlertFirstButtonReturn) { Download(release); return; }
            } else if (asked) {
                NSString *title = newer ? [NSString stringWithFormat:@"Soragh %@ needs macOS %@", release[@"version"], release[@"minimum"]] : release || status == 404 ? @"Soragh is up to date" : @"Couldn't look for updates";
                Say(title, release || status == 404 ? nil : status == 200 ? @"The answer was not signed by Soragh's author, so it was ignored." : e.localizedDescription ?: @"GitHub did not answer as expected.", @[ @"OK" ]);
            }
            busy = NO;
        });
    }] resume];
}

BOOL VQUpdateAutomatic(void) { return ![[NSUserDefaults standardUserDefaults] boolForKey:@"UpdateManual"]; }
void VQUpdateSetAutomatic(BOOL on) { [[NSUserDefaults standardUserDefaults] setBool:!on forKey:@"UpdateManual"]; }
void VQUpdateCheckNow(void) { Check(YES); }
void VQUpdateStart(void) {
    void (^look)(NSTimer *) = ^(__unused NSTimer *t) {
        NSDate *last = [[NSUserDefaults standardUserDefaults] objectForKey:@"UpdateChecked"];
        if (VQUpdateAutomatic() && !([last isKindOfClass:[NSDate class]] && fabs(last.timeIntervalSinceNow) < 86400)) Check(NO);
    };
    [NSTimer scheduledTimerWithTimeInterval:5 repeats:NO block:look];
    [NSTimer scheduledTimerWithTimeInterval:3600 repeats:YES block:look];
}
void VQUpdateWillQuit(void) {
    if (!installed) return;
    NSTask *t = [[NSTask alloc] init];   // waits until this process is gone, then opens the app again
    t.executableURL = [NSURL fileURLWithPath:@"/bin/sh"];
    t.arguments = @[ @"-c", @"while /bin/kill -0 \"$1\" 2>/dev/null; do /bin/sleep 0.2; done; /usr/bin/open \"$2\"", @"sh",
                     [NSString stringWithFormat:@"%d", [NSProcessInfo processInfo].processIdentifier], [NSBundle mainBundle].bundlePath ];
    [t launchAndReturnError:NULL];
}
