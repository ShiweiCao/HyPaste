// One-time local setup. Import directly from a pipe, never a private key file.
#import <Foundation/Foundation.h>
#import <Security/Security.h>

static void check(OSStatus status) {
    if (status == errSecSuccess) return;
    NSString *message = CFBridgingRelease(SecCopyErrorMessageString(status, NULL));
    fprintf(stderr, "HyPaste Keychain: %s (%d)\n", message.UTF8String, (int)status);
    exit(1);
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc != 2 || isatty(STDIN_FILENO)) return 2;
        SecKeychainRef login = NULL;
        SecTrustedApplicationRef signer = NULL;
        SecAccessRef access = NULL;
        check(SecKeychainOpen(argv[1], &login));
        check(SecTrustedApplicationCreateFromPath("/usr/bin/codesign", &signer));
        check(SecAccessCreate(CFSTR("HyPaste Local Code Signing"),
            (__bridge CFArrayRef)@[(__bridge id)signer], &access));

        NSArray *attributes = @[(__bridge id)kSecAttrIsPermanent, (__bridge id)kSecAttrIsSensitive];
        NSArray *usage = @[(__bridge id)kSecAttrCanSign];
        SecItemImportExportKeyParameters params = {
            .version = SEC_KEY_IMPORT_EXPORT_PARAMS_VERSION,
            .accessRef = access,
            .keyUsage = (__bridge CFArrayRef)usage,
            .keyAttributes = (__bridge CFArrayRef)attributes
        };
        NSData *input = [NSFileHandle.fileHandleWithStandardInput readDataToEndOfFile];
        SecExternalFormat format = kSecFormatPEMSequence;
        SecExternalItemType type = kSecItemTypeAggregate;
        check(SecItemImport((__bridge CFDataRef)input, NULL, &format, &type, 0, &params, login, NULL));
        CFRelease(access);
        CFRelease(signer);
        CFRelease(login);
    }
    return 0;
}
