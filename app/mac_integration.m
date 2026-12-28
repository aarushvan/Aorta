#import <AppKit/AppKit.h>
#include <CommonCrypto/CommonDigest.h>
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/stat.h>
#include <sys/sysctl.h>
#include <sys/utsname.h>
#include <unistd.h>

static NSString *const releasePage = @"https://github.com/aarushvan/Aorta/releases/latest";
static NSString *const stableBundleID = @"com.aorta.editor";
static NSString *const nightlyBundleID = @"com.aorta.editor.nightly";

static NSString *bundle_value(NSString *key) {
    id value = [NSBundle.mainBundle objectForInfoDictionaryKey:key];
    return [value isKindOfClass:NSString.class] ? value : nil;
}

static BOOL is_nightly(void) {
    return [NSBundle.mainBundle.bundleIdentifier isEqualToString:nightlyBundleID];
}

static BOOL is_packaged(void) {
    NSString *identifier = NSBundle.mainBundle.bundleIdentifier;
    return [identifier isEqualToString:stableBundleID] || [identifier isEqualToString:nightlyBundleID];
}

static NSURL *applications_dir(void) {
    return [NSFileManager.defaultManager URLsForDirectory:NSApplicationDirectory inDomains:NSLocalDomainMask].firstObject;
}

static NSURL *user_applications_dir(void) {
    return [NSFileManager.defaultManager URLsForDirectory:NSApplicationDirectory inDomains:NSUserDomainMask].firstObject;
}

static BOOL applications_install_prompt_dismissed(void) {
    return [NSUserDefaults.standardUserDefaults boolForKey:@"AortaSkipApplicationsInstallPrompt"];
}

static void dismiss_applications_install_prompt(void) {
    [NSUserDefaults.standardUserDefaults setBool:YES forKey:@"AortaSkipApplicationsInstallPrompt"];
}

static BOOL in_applications(void) {
    NSURL *bundle = NSBundle.mainBundle.bundleURL.URLByResolvingSymlinksInPath;
    for (NSURL *directory in [NSFileManager.defaultManager URLsForDirectory:NSApplicationDirectory
                                                                 inDomains:NSLocalDomainMask | NSUserDomainMask]) {
        NSString *prefix = [directory.URLByResolvingSymlinksInPath.path stringByAppendingString:@"/"];
        if ([bundle.path hasPrefix:prefix]) return YES;
    }
    return NO;
}

static NSString *homebrew_prefix_for_install(void) {
    if (is_nightly()) return nil;
    NSString *executable = NSBundle.mainBundle.executableURL.URLByResolvingSymlinksInPath.path;
    for (NSString *prefix in @[@"/opt/homebrew", @"/usr/local"]) {
        NSString *cask = [prefix stringByAppendingPathComponent:@"Caskroom/aorta/.metadata"];
        NSURL *command = [NSURL fileURLWithPath:[prefix stringByAppendingPathComponent:@"bin/aorta"]];
        if ([NSFileManager.defaultManager fileExistsAtPath:cask] &&
            [command.URLByResolvingSymlinksInPath.path isEqualToString:executable]) return prefix;
    }
    return nil;
}

static BOOL brew_managed(void) {
    if (is_nightly()) return NO;
    if (homebrew_prefix_for_install()) return YES;
    return [bundle_value(@"AortaInstallMethod") isEqualToString:@"homebrew"];
}

// Only the fixed Homebrew prefixes are considered, and only after the cask
// metadata and CLI link confirm that Homebrew owns this exact app bundle.
static NSString *fixed_homebrew_executable(void) {
    NSString *prefix = homebrew_prefix_for_install();
    if (!prefix) return nil;
    NSString *brew = [prefix stringByAppendingPathComponent:@"bin/brew"];
    BOOL isDirectory = NO;
    NSFileManager *files = NSFileManager.defaultManager;
    if (![files fileExistsAtPath:brew isDirectory:&isDirectory] || isDirectory) return nil;
    return access(brew.fileSystemRepresentation, X_OK) == 0 ? brew : nil;
}

static NSString *install_method(void) {
    if (!is_packaged()) return @"development";
    if (is_nightly()) return @"nightly";
    if (brew_managed()) return @"homebrew";
    return @"direct";
}

static NSURL *local_command(void) {
    NSURL *bin = [NSFileManager.defaultManager.homeDirectoryForCurrentUser
        URLByAppendingPathComponent:@".local/bin" isDirectory:YES];
    return [bin URLByAppendingPathComponent:is_nightly() ? @"aorta-nightly" : @"aorta"];
}

static BOOL command_points_here(NSURL *command) {
    return [command.URLByResolvingSymlinksInPath.path
        isEqualToString:NSBundle.mainBundle.executableURL.URLByResolvingSymlinksInPath.path];
}

static NSString *resolved_executable_path(void) {
    return NSBundle.mainBundle.executableURL.URLByResolvingSymlinksInPath.path;
}

static NSString *cpu_arch(void) {
#if defined(__arm64__)
    NSString *binaryArch = @"arm64";
#elif defined(__x86_64__)
    NSString *binaryArch = @"x86_64";
#else
    struct utsname uts;
    NSString *binaryArch = uname(&uts) == 0 ? [NSString stringWithUTF8String:uts.machine] : @"unknown";
#endif
    int translated = 0;
    size_t size = sizeof(translated);
    if (sysctlbyname("sysctl.proc_translated", &translated, &size, NULL, 0) == 0 && translated == 1) {
        return [NSString stringWithFormat:@"%@ (Rosetta)", binaryArch];
    }
    return binaryArch;
}

static NSString *executable_sha256(void) {
    NSString *path = resolved_executable_path();
    if (!path.length) return @"unavailable";
    int fd = open(path.fileSystemRepresentation, O_RDONLY);
    if (fd < 0) return @"unavailable";
    struct stat st;
    if (fstat(fd, &st) != 0 || !S_ISREG(st.st_mode)) {
        close(fd);
        return @"unavailable";
    }
    CC_SHA256_CTX ctx;
    CC_SHA256_Init(&ctx);
    unsigned char buffer[65536];
    for (;;) {
        ssize_t n = read(fd, buffer, sizeof(buffer));
        if (n > 0) {
            CC_SHA256_Update(&ctx, buffer, (CC_LONG)n);
        } else if (n == 0) {
            break;
        } else if (errno != EINTR) {
            close(fd);
            return @"unavailable";
        }
    }
    close(fd);
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256_Final(digest, &ctx);
    NSMutableString *hex = [NSMutableString stringWithCapacity:CC_SHA256_DIGEST_LENGTH * 2];
    for (size_t i = 0; i < CC_SHA256_DIGEST_LENGTH; i++) {
        [hex appendFormat:@"%02x", digest[i]];
    }
    return hex;
}

static BOOL metal_trace_enabled(void) {
    const char *value = getenv("BLOOD_UI_METAL_TRACE");
    if (!value || value[0] < '0' || value[0] > '9') return NO;
    char *end = NULL;
    unsigned long n = strtoul(value, &end, 10);
    return end != value && end && *end == '\0' && n != 0uL;
}

static NSString *renderer_info(BOOL rendererActive) {
    BOOL trace = metal_trace_enabled();
    if (rendererActive) {
        return trace ? @"Metal (trace enabled)" : @"Metal";
    }
    return trace ? @"Metal (not initialized, trace enabled)" : @"Metal (not initialized)";
}

static NSString *cli_name(void) {
    return is_nightly() ? @"aorta-nightly" : @"aorta";
}

static NSString *path_status(void) {
    const char *rawPath = getenv("PATH");
    if (!rawPath || !*rawPath) return @"no (PATH unset or empty)";
    NSString *pathEnv = [NSString stringWithUTF8String:rawPath];
    if (!pathEnv.length) return @"no (PATH unset or empty)";
    NSString *name = cli_name();
    NSString *selfPath = resolved_executable_path();
    NSFileManager *files = NSFileManager.defaultManager;
    for (NSString *entry in [pathEnv componentsSeparatedByString:@":"]) {
        NSString *dir = entry.length ? entry : files.currentDirectoryPath;
        NSString *candidate = [dir stringByAppendingPathComponent:name];
        BOOL isDir = NO;
        if (![files fileExistsAtPath:candidate isDirectory:&isDir] || isDir) continue;
        if (access(candidate.fileSystemRepresentation, X_OK) != 0) continue;
        NSString *resolved = [NSURL fileURLWithPath:candidate].URLByResolvingSymlinksInPath.path;
        return [resolved isEqualToString:selfPath] ? @"yes" : @"another executable takes precedence";
    }
    if (command_points_here(local_command())) return @"no (linked outside PATH)";
    return @"no";
}

static NSString *diagnostics_for_context(BOOL rendererActive) {
    return [NSString stringWithFormat:
        @"Aorta %@ (build %@)\n"
        "macOS %@\n"
        "Architecture: %@\n"
        "Bundle ID: %@\n"
        "Install method: %@\n"
        "In Applications: %@\n"
        "Executable SHA-256: %@\n"
        "Renderer: %@\n"
        "CLI linked: %@\n"
        "%@ on PATH: %@\n",
        bundle_value(@"CFBundleShortVersionString") ?: @"development",
        bundle_value(@"CFBundleVersion") ?: @"unknown",
        NSProcessInfo.processInfo.operatingSystemVersionString,
        cpu_arch(),
        NSBundle.mainBundle.bundleIdentifier ?: @"unbundled",
        install_method(),
        in_applications() ? @"yes" : @"no",
        executable_sha256(),
        renderer_info(rendererActive),
        brew_managed() || command_points_here(local_command()) ? @"yes" : @"no",
        cli_name(),
        path_status()];
}

static NSString *diagnostics(void) {
    return diagnostics_for_context(YES);
}

void aorta_mac_doctor(void) {
    @autoreleasepool {
        fputs(diagnostics_for_context(NO).UTF8String, stdout);
    }
}

static NSAlert *make_alert(NSString *title, NSString *details) {
    NSAlert *alert = [NSAlert new];
    alert.messageText = title;
    alert.informativeText = details;
    return alert;
}

static void show_message(NSString *title, NSString *details) {
    NSAlert *alert = make_alert(title, details);
    [alert addButtonWithTitle:@"OK"];
    [alert runModal];
}

static void offer_applications_install(void) {
    if (in_applications() || brew_managed() || applications_install_prompt_dismissed()) return;
    NSURL *source = NSBundle.mainBundle.bundleURL;
    NSString *name = is_nightly() ? @"Aorta Nightly.app" : @"Aorta.app";
    NSFileManager *files = NSFileManager.defaultManager;
    NSURL *primary = applications_dir();
    NSURL *user = user_applications_dir();
    NSURL *destination = [primary URLByAppendingPathComponent:name isDirectory:YES];
    if (!destination) return;
    if ([files fileExistsAtPath:destination.path]) {
        NSAlert *alert = make_alert(@"Aorta is already in Applications",
            @"This copy is running from another location. Open the installed copy from Applications when you’re ready to switch.");
        [alert addButtonWithTitle:@"Show Installed Copy"];
        [alert addButtonWithTitle:@"Continue Here"];
        if ([alert runModal] == NSAlertFirstButtonReturn) {
            [NSWorkspace.sharedWorkspace activateFileViewerSelectingURLs:@[destination]];
        } else {
            dismiss_applications_install_prompt();
        }
        return;
    }
    NSAlert *alert = make_alert(@"Install in Applications?",
        @"Copy this app to Applications so it stays available after you eject the disk image. Your current window will stay open. Choose Continue Here to run it from its current location without being asked again.");
    [alert addButtonWithTitle:@"Copy to Applications"];
    [alert addButtonWithTitle:@"Continue Here"];
    if ([alert runModal] != NSAlertFirstButtonReturn) {
        dismiss_applications_install_prompt();
        return;
    }

    // Prefer /Applications; fall back to the per-user ~/Applications when the primary folder
    // is not writable, so running outside the system Applications folder is never forced.
    NSURL *targetDir = primary;
    NSURL *target = destination;
    NSURL *temporary = nil;
    NSError *error = nil;
    NSString *temporaryName = [NSString stringWithFormat:@".aorta-install-%@", NSUUID.UUID.UUIDString];
    temporary = [targetDir URLByAppendingPathComponent:temporaryName isDirectory:YES];
    if (![files createDirectoryAtURL:temporary withIntermediateDirectories:NO attributes:nil error:&error]) {
        if (!user) {
            show_message(@"Couldn’t install in Applications", error.localizedDescription);
            return;
        }
        targetDir = user;
        target = [targetDir URLByAppendingPathComponent:name isDirectory:YES];
        temporary = [targetDir URLByAppendingPathComponent:temporaryName isDirectory:YES];
        error = nil;
        if (![files createDirectoryAtURL:targetDir withIntermediateDirectories:YES attributes:nil error:&error] ||
            ![files createDirectoryAtURL:temporary withIntermediateDirectories:NO attributes:nil error:&error]) {
            show_message(@"Couldn’t install in Applications", error.localizedDescription);
            return;
        }
    }
    NSURL *staged = [temporary URLByAppendingPathComponent:name isDirectory:YES];
    BOOL installed = [files copyItemAtURL:source toURL:staged error:&error] &&
        [files moveItemAtURL:staged toURL:target error:&error];
    [files removeItemAtURL:temporary error:NULL];
    if (installed) {
        [NSWorkspace.sharedWorkspace activateFileViewerSelectingURLs:@[target]];
    } else {
        show_message(@"Couldn’t install in Applications", error.localizedDescription);
    }
}

static BOOL stable_version(NSString *value) {
    if (!value.length) return NO;
    return [value rangeOfString:@"^[0-9]+\\.[0-9]+\\.[0-9]+$" options:NSRegularExpressionSearch].location != NSNotFound;
}

// Build the download link ourselves from the verified release version. It is
// only offered when GitHub lists exactly that asset at that fixed URL with a
// SHA-256 digest. The link is opened in the browser, never downloaded or run.
static NSURL *verified_direct_dmg_url(NSString *version, id json) {
    if (!stable_version(version) || ![json isKindOfClass:NSDictionary.class]) return nil;
    id assets = ((NSDictionary *)json)[@"assets"];
    if (![assets isKindOfClass:NSArray.class]) return nil;
    NSArray<NSString *> *names = @[
        [NSString stringWithFormat:@"Aorta-%@-macos-arm64.dmg", version],
        [NSString stringWithFormat:@"Aorta-%@-macos-arm64-unsigned.dmg", version]
    ];
    for (NSString *name in names) {
        NSString *fixed = [NSString stringWithFormat:
            @"https://github.com/aarushvan/Aorta/releases/download/v%@/%@", version, name];
        NSURL *url = [NSURL URLWithString:fixed];
        if (![url.scheme isEqualToString:@"https"] || ![url.host isEqualToString:@"github.com"] || !url.path.length) continue;
        NSUInteger matches = 0;
        BOOL valid = YES;
        for (id asset in (NSArray *)assets) {
            if (![asset isKindOfClass:NSDictionary.class]) continue;
            id assetName = ((NSDictionary *)asset)[@"name"];
            if (![assetName isKindOfClass:NSString.class] || ![assetName isEqualToString:name]) continue;
            matches++;
            id downloadURL = ((NSDictionary *)asset)[@"browser_download_url"];
            id digest = ((NSDictionary *)asset)[@"digest"];
            if (![downloadURL isKindOfClass:NSString.class] || ![downloadURL isEqualToString:fixed] ||
                ![digest isKindOfClass:NSString.class] ||
                [digest rangeOfString:@"^sha256:[0-9a-fA-F]{64}$" options:NSRegularExpressionSearch].location == NSNotFound) {
                valid = NO;
            }
        }
        if (matches == 1 && valid) return url;
    }
    return nil;
}

static NSString *task_output_text(NSData *data) {
    if (!data.length) return @"";
    NSString *text = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    if (!text) text = [[NSString alloc] initWithData:data encoding:NSISOLatin1StringEncoding] ?: @"";
    text = [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (text.length > 3000) text = [text substringFromIndex:text.length - 3000];
    return text;
}

@interface AortaMacMenu : NSObject
- (void)installCLI:(id)sender;
- (void)copyDiagnostics:(id)sender;
- (void)checkForUpdates:(id)sender;
- (void)checkForUpdatesAutomatically;
- (void)openDocumentOrFolder:(id)sender;
- (void)toggleTerminal:(id)sender;
- (void)showExtensions:(id)sender;
@end

@implementation AortaMacMenu {
    BOOL _checking;
    BOOL _upgrading;
}

- (void)installCLI:(id)sender {
    if (brew_managed()) {
        show_message(@"Homebrew manages the Aorta command", @"Run brew upgrade --cask aorta to update the app and its command.");
        return;
    }
    if (!in_applications()) {
        show_message(@"Open Aorta from Applications first", @"Install the app in Applications and open that copy to set up the command.");
        return;
    }
    NSURL *command = local_command();
    NSError *error = nil;
    BOOL created = [NSFileManager.defaultManager createDirectoryAtURL:command.URLByDeletingLastPathComponent
                                         withIntermediateDirectories:YES attributes:nil error:&error];
    if (!created) {
        show_message(@"Couldn’t create the command directory", error.localizedDescription);
        return;
    }
    if (!command_points_here(command) &&
        symlink(NSBundle.mainBundle.executableURL.fileSystemRepresentation, command.fileSystemRepresentation) != 0) {
        int status = errno;
        show_message(@"Couldn’t install the Aorta command",
            status == EEXIST ? @"A command already exists at that location. Move it before trying again."
                             : [NSString stringWithUTF8String:strerror(status)]);
        return;
    }
    show_message(@"Aorta command installed",
        [NSString stringWithFormat:@"Run ~/.local/bin/%@, or add ~/.local/bin to PATH and run %@.",
            command.lastPathComponent, command.lastPathComponent]);
}

- (void)copyDiagnostics:(id)sender {
    NSPasteboard *clipboard = NSPasteboard.generalPasteboard;
    [clipboard clearContents];
    [clipboard setString:diagnostics() forType:NSPasteboardTypeString];
}

// macOS File > Open… accepts both documents and folders, matching Finder and VS Code.
// The chosen paths go through the same application:openFiles: queue as Finder launches.
- (void)openDocumentOrFolder:(id)sender {
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    panel.canChooseFiles = YES;
    panel.canChooseDirectories = YES;
    panel.allowsMultipleSelection = YES;
    panel.prompt = @"Open";
    if ([panel runModal] != NSModalResponseOK) return;
    NSMutableArray<NSString *> *paths = [NSMutableArray arrayWithCapacity:panel.URLs.count];
    for (NSURL *url in panel.URLs) {
        if (url.path.length) [paths addObject:url.path];
    }
    if (!paths.count) return;
    id<NSApplicationDelegate> delegate = (id<NSApplicationDelegate>)NSApp.delegate;
    if ([delegate respondsToSelector:@selector(application:openFiles:)]) {
        [delegate application:NSApp openFiles:paths];
    }
}

- (void)postShortcut:(NSString *)characters keyCode:(unsigned short)keyCode modifiers:(NSEventModifierFlags)modifiers {
    NSEvent *event = [NSEvent keyEventWithType:NSEventTypeKeyDown
        location:NSZeroPoint modifierFlags:modifiers timestamp:NSProcessInfo.processInfo.systemUptime
        windowNumber:0 context:nil characters:characters charactersIgnoringModifiers:characters
        isARepeat:NO keyCode:keyCode];
    if (event) [NSApp postEvent:event atStart:NO];
}

// View > Toggle Terminal sends the same Command+` chord the app already handles.
- (void)toggleTerminal:(id)sender {
    [self postShortcut:@"`" keyCode:50 modifiers:NSEventModifierFlagCommand];
}

// View > Extensions sends the same Command+Shift+X chord the app already handles.
- (void)showExtensions:(id)sender {
    [self postShortcut:@"x" keyCode:7 modifiers:NSEventModifierFlagCommand | NSEventModifierFlagShift];
}

- (void)checkForUpdates:(id)sender {
    [self fetchReleaseInteractive:YES];
}

- (void)checkForUpdatesAutomatically {
    if (!in_applications() || is_nightly() || [NSProcessInfo.processInfo.environment[@"AORTA_NO_UPDATE_CHECK"] isEqualToString:@"1"]) return;
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSTimeInterval now = NSDate.date.timeIntervalSince1970;
    NSTimeInterval last = [defaults doubleForKey:@"LastReleaseCheck"];
    if (last <= now && now - last < 24 * 60 * 60) return;
    [defaults setDouble:now forKey:@"LastReleaseCheck"];
    [self fetchReleaseInteractive:NO];
}

- (void)upgradeWithHomebrew {
    if (_upgrading) return;
    NSString *brew = fixed_homebrew_executable();
    NSString *manual = [brew isKindOfClass:NSString.class]
        ? [NSString stringWithFormat:@"%@ upgrade --cask aorta", brew]
        : @"brew upgrade --cask aorta";
    if (!brew_managed() || !brew) {
        show_message(@"Homebrew upgrade unavailable",
            [NSString stringWithFormat:@"This app could not be verified as a Homebrew-managed installation. Run %@ in Terminal.", manual]);
        return;
    }
    if (geteuid() == 0) {
        show_message(@"Run the Homebrew upgrade as your normal user",
            [NSString stringWithFormat:@"Aorta will not run Homebrew with elevated privileges. Run %@ in Terminal.", manual]);
        return;
    }
    _upgrading = YES;
    NSTask *task = [NSTask new];
    task.executableURL = [NSURL fileURLWithPath:brew];
    task.arguments = @[@"upgrade", @"--cask", @"aorta"];
    NSPipe *pipe = [NSPipe pipe];
    task.standardOutput = pipe;
    task.standardError = pipe;
    task.standardInput = [NSFileHandle fileHandleWithNullDevice];
    NSFileHandle *reader = pipe.fileHandleForReading;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        BOOL launched = NO;
        int status = 0;
        NSData *data = nil;
        NSString *failure = nil;
        @try {
            NSError *error = nil;
            launched = [task launchAndReturnError:&error];
            if (!launched) {
                failure = error.localizedDescription ?: @"Homebrew could not be started.";
            } else {
                data = [reader readDataToEndOfFile];
                [task waitUntilExit];
                status = task.terminationStatus;
            }
        } @catch (NSException *exception) {
            failure = exception.reason ?: @"Homebrew could not be started.";
        }
        NSString *output = task_output_text(data);
        dispatch_async(dispatch_get_main_queue(), ^{
            self->_upgrading = NO;
            if (failure) {
                show_message(@"Couldn’t upgrade with Homebrew",
                    [NSString stringWithFormat:@"%@\n\nRun %@ in Terminal. Your current window and data were not changed.",
                        failure, manual]);
            } else if (status != 0) {
                show_message(@"Couldn’t upgrade with Homebrew",
                    [NSString stringWithFormat:@"Homebrew exited with status %d.%@\n\nRun %@ in Terminal. Your current window and data were not changed.",
                        status, output.length ? [NSString stringWithFormat:@"\n\n%@", output] : @"", manual]);
            } else {
                show_message(@"Homebrew upgrade finished",
                    [NSString stringWithFormat:@"Quit and reopen Aorta when you’re ready to use the new version. Aorta did not restart, and your current window and data were left untouched.\n\nManual command: %@", manual]);
            }
        });
    });
}

- (void)fetchReleaseInteractive:(BOOL)interactive {
    if (_checking) return;
    if (is_nightly()) {
        show_message(@"Aorta Nightly updates",
            @"Install a newer nightly from the same preview channel. Stable releases use a separate installation.");
        return;
    }
    NSString *current = bundle_value(@"CFBundleShortVersionString");
    if (!stable_version(current)) return;
    _checking = YES;
    NSURL *url = [NSURL URLWithString:@"https://api.github.com/repos/aarushvan/Aorta/releases/latest"];
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url
        cachePolicy:NSURLRequestUseProtocolCachePolicy timeoutInterval:15];
    [request setValue:@"application/vnd.github+json" forHTTPHeaderField:@"Accept"];
    [request setValue:@"Aorta" forHTTPHeaderField:@"User-Agent"];
    NSURLSession *session = [NSURLSession sessionWithConfiguration:NSURLSessionConfiguration.ephemeralSessionConfiguration];
    NSURLSessionDataTask *task = [session dataTaskWithRequest:request
        completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        NSHTTPURLResponse *http = [response isKindOfClass:NSHTTPURLResponse.class] ? (id)response : nil;
        id json = !error && http.statusCode == 200 && data.length <= 1024 * 1024 && data.length
            ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
        id tag = [json isKindOfClass:NSDictionary.class] ? json[@"tag_name"] : nil;
        NSString *latest = [tag isKindOfClass:NSString.class] && [tag hasPrefix:@"v"]
            ? [tag substringFromIndex:1] : nil;
        NSURL *directDMG = verified_direct_dmg_url(latest, json);
        dispatch_async(dispatch_get_main_queue(), ^{
            self->_checking = NO;
            if (![latest isKindOfClass:NSString.class] || !stable_version(latest)) {
                if (interactive) show_message(@"Couldn’t check for updates", @"Try again later.");
            } else if ([latest compare:current options:NSNumericSearch] != NSOrderedDescending) {
                if (interactive) show_message(@"Aorta is up to date", [NSString stringWithFormat:@"You’re running %@.", current]);
            } else {
                NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
                if (!interactive && [[defaults stringForKey:@"LastNotifiedRelease"] isEqualToString:latest]) return;
                [defaults setObject:latest forKey:@"LastNotifiedRelease"];
                NSString *title = [NSString stringWithFormat:@"Aorta %@ is available", latest];
                if (brew_managed()) {
                    NSString *brew = fixed_homebrew_executable();
                    if (brew) {
                        NSString *manual = [NSString stringWithFormat:@"%@ upgrade --cask aorta", brew];
                        NSAlert *alert = make_alert(title,
                            [NSString stringWithFormat:@"Homebrew manages this installation. Upgrade now, or run %@ manually in Terminal. Your current window stays open; Aorta will not restart or change your data.", manual]);
                        [alert addButtonWithTitle:@"Upgrade with Homebrew"];
                        [alert addButtonWithTitle:@"Later"];
                        if ([alert runModal] == NSAlertFirstButtonReturn) [self upgradeWithHomebrew];
                    } else {
                        show_message(title,
                            @"Homebrew manages this installation, but a supported fixed Homebrew location could not be verified. Run brew upgrade --cask aorta in Terminal.");
                    }
                } else {
                    NSAlert *alert = make_alert(title,
                        @"Download the latest disk image, open it, and replace your copy in Applications. Download DMG opens the GitHub download in your browser; Aorta won’t open or run the disk image. You can also open the release page and choose the download yourself.");
                    if (directDMG) {
                        [alert addButtonWithTitle:@"Download DMG"];
                        [alert addButtonWithTitle:@"Open Release Page"];
                        [alert addButtonWithTitle:@"Later"];
                        NSModalResponse choice = [alert runModal];
                        if (choice == NSAlertFirstButtonReturn) {
                            [NSWorkspace.sharedWorkspace openURL:directDMG];
                        } else if (choice == NSAlertSecondButtonReturn) {
                            [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:releasePage]];
                        }
                    } else {
                        [alert addButtonWithTitle:@"Open Release Page"];
                        [alert addButtonWithTitle:@"Later"];
                        if ([alert runModal] == NSAlertFirstButtonReturn) {
                            [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:releasePage]];
                        }
                    }
                }
            }
        });
    }];
    [task resume];
    [session finishTasksAndInvalidate];
}
@end

void aorta_mac_prepare(void) {
    @autoreleasepool {
        if (!is_packaged()) return;
        if (is_nightly()) {
            const char *data = getenv("AORTA_DATA_DIR");
            if (!data || !*data) {
                NSString *support = [NSFileManager.defaultManager
                    URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask].firstObject.path;
                NSString *root = [support stringByAppendingPathComponent:@"Aorta Nightly"];
                if (root.isAbsolutePath) setenv("AORTA_DATA_DIR", root.fileSystemRepresentation, 1);
            }
        }
        [NSNotificationCenter.defaultCenter addObserverForName:NSApplicationDidFinishLaunchingNotification
            object:nil queue:nil usingBlock:^(NSNotification *notice) {
            static AortaMacMenu *target;
            target = [AortaMacMenu new];
            // File > Open… follows macOS convention and accepts files or folders. Keep the
            // application menu first so the update/CLI/diagnostics rows stay in the app menu.
            NSMenuItem *fileItem = [[NSMenuItem alloc] init];
            NSMenu *fileMenu = [[NSMenu alloc] initWithTitle:@"File"];
            NSMenuItem *open = [fileMenu addItemWithTitle:@"Open…" action:@selector(openDocumentOrFolder:) keyEquivalent:@"o"];
            open.target = target;
            fileItem.submenu = fileMenu;
            [NSApp.mainMenu insertItem:fileItem atIndex:1];

            for (NSMenuItem *top in NSApp.mainMenu.itemArray) {
                if (![top.submenu.title isEqualToString:@"View"]) continue;
                [top.submenu addItem:[NSMenuItem separatorItem]];
                NSMenuItem *terminal = [[NSMenuItem alloc] initWithTitle:@"Toggle Terminal" action:@selector(toggleTerminal:) keyEquivalent:@""];
                terminal.target = target;
                [top.submenu addItem:terminal];
                NSMenuItem *extensions = [[NSMenuItem alloc] initWithTitle:@"Extensions" action:@selector(showExtensions:) keyEquivalent:@""];
                extensions.target = target;
                [top.submenu addItem:extensions];
                break;
            }

            NSMenu *menu = NSApp.mainMenu.itemArray.firstObject.submenu;
            if (!menu.numberOfItems) return;
            NSArray<NSString *> *titles = @[@"Check for Updates…", @"Install Command-Line Tool…", @"Copy Diagnostics"];
            SEL actions[] = {@selector(checkForUpdates:), @selector(installCLI:), @selector(copyDiagnostics:)};
            [menu insertItem:NSMenuItem.separatorItem atIndex:1];
            for (NSUInteger i = 0; i < titles.count; i++) {
                NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:titles[i] action:actions[i] keyEquivalent:@""];
                item.target = target;
                [menu insertItem:item atIndex:i + 2];
            }
            // Schedule after finishLaunching so AppKit can deliver the initial Finder batch.
            dispatch_async(dispatch_get_main_queue(), ^{
                offer_applications_install();
                [target checkForUpdatesAutomatically];
            });
        }];
    }
}
