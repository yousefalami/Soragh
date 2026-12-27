// Author: Yousef Alami - https://github.com/yousefalami
// The key that signs releases. Used by release/release.sh; the private key comes from the standard input.
//   sign new                    prints a new private key, then its public half
//   sign public                 prints the public half
//   sign file payload.json      prints the signed update.json
#import <Foundation/Foundation.h>
#import <Security/Security.h>

static NSString *Text(CFDataRef d) { return [(__bridge NSData *)d base64EncodedStringWithOptions:0]; }
static int Fail(const char *why) { fprintf(stderr, "sign: %s\n", why); return 1; }

int main(int c, char **v) {
    @autoreleasepool {
        NSString *what = c > 1 ? @(v[1]) : @"";
        SecKeyRef key = NULL;
        if ([what isEqual:@"new"]) {
            key = SecKeyCreateRandomKey((__bridge CFDictionaryRef)@{ (__bridge id)kSecAttrKeyType : (__bridge id)kSecAttrKeyTypeECSECPrimeRandom, (__bridge id)kSecAttrKeySizeInBits : @256 }, NULL);
        } else {
            NSString *s = [[NSString alloc] initWithData:[[NSFileHandle fileHandleWithStandardInput] readDataToEndOfFile] encoding:NSUTF8StringEncoding];
            NSData *d = [[NSData alloc] initWithBase64EncodedString:[s stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] options:0];
            if (d.length) key = SecKeyCreateWithData((__bridge CFDataRef)d, (__bridge CFDictionaryRef)@{ (__bridge id)kSecAttrKeyType : (__bridge id)kSecAttrKeyTypeECSECPrimeRandom, (__bridge id)kSecAttrKeyClass : (__bridge id)kSecAttrKeyClassPrivate }, NULL);
        }
        if (!key) return Fail("no key");
        NSString *public = Text(SecKeyCopyExternalRepresentation(SecKeyCopyPublicKey(key), NULL));
        if ([what isEqual:@"new"]) printf("%s\n%s\n", Text(SecKeyCopyExternalRepresentation(key, NULL)).UTF8String, public.UTF8String);
        else if ([what isEqual:@"public"]) printf("%s\n", public.UTF8String);
        else if ([what isEqual:@"file"] && c > 2) {
            NSData *payload = [NSData dataWithContentsOfFile:@(v[2])];
            if (!payload || ![NSJSONSerialization JSONObjectWithData:payload options:0 error:NULL]) return Fail("the payload is not JSON");
            CFDataRef signature = SecKeyCreateSignature(key, kSecKeyAlgorithmECDSASignatureMessageX962SHA256, (__bridge CFDataRef)payload, NULL);
            if (!signature) return Fail("could not sign");
            NSData *out = [NSJSONSerialization dataWithJSONObject:@{ @"payload" : [payload base64EncodedStringWithOptions:0], @"signature" : Text(signature) } options:0 error:NULL];
            fwrite(out.bytes, 1, out.length, stdout);
        } else return Fail("usage: sign new | public | file payload.json");
    }
    return 0;
}
