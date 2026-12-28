#import <AppKit/AppKit.h>
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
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

static BOOL in_applications(void) {
    NSURL *bundle = NSBundle.mainBundle.bundleURL.URLByResolvingSymlinksInPath;
    for (NSURL *directory in [NSFileManager.defaultManager URLsForDirectory:NSApplicationDirectory
                                                                 inDomains:NSLocalDomainMask | NSUserDomainMask]) {
        NSString *prefix = [directory.URLByResolvingSymlinksInPath.path stringByAppendingString:@"/"];
        if ([bundle.path hasPrefix:prefix]) return YES;
    }
    return NO;
}

static BOOL brew_managed(void) {
    if (is_nightly()) return NO;
    if ([bundle_value(@"AortaInstallMethod") isEqualToString:@"homebrew"]) return YES;
    NSString *executable = NSBundle.mainBundle.executableURL.URLByResolvingSymlinksInPath.path;
    for (NSString *prefix in @[@"/opt/homebrew", @"/usr/local"]) {
        NSString *cask = [prefix stringByAppendingPathComponent:@"Caskroom/aorta/.metadata"];
        NSURL *command = [NSURL fileURLWithPath:[prefix stringByAppendingPathComponent:@"bin/aorta"]];
        if ([NSFileManager.defaultManager fileExistsAtPath:cask] &&
            [command.URLByResolvingSymlinksInPath.path isEqualToString:executable]) return YES;
    }
    return NO;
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

static NSString *diagnostics(void) {
    return [NSString stringWithFormat:
        @"Aorta %@ (build %@)\nmacOS %@\nBundle ID: %@\nInstall method: %@\nIn Applications: %@\nCLI linked: %@\n",
        bundle_value(@"CFBundleShortVersionString") ?: @"development",
        bundle_value(@"CFBundleVersion") ?: @"unknown",
        NSProcessInfo.processInfo.operatingSystemVersionString,
        NSBundle.mainBundle.bundleIdentifier ?: @"unbundled",
        install_method(), in_applications() ? @"yes" : @"no",
        brew_managed() || command_points_here(local_command()) ? @"yes" : @"no"];
}

void aorta_mac_doctor(void) {
    @autoreleasepool {
        fputs(diagnostics().UTF8String, stdout);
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
    if (in_applications() || brew_managed()) return;
    NSURL *source = NSBundle.mainBundle.bundleURL;
    NSString *name = is_nightly() ? @"Aorta Nightly.app" : @"Aorta.app";
    NSURL *destination = [applications_dir() URLByAppendingPathComponent:name isDirectory:YES];
    if (!destination) return;
    if ([NSFileManager.defaultManager fileExistsAtPath:destination.path]) {
        NSAlert *alert = make_alert(@"Aorta is already in Applications",
            @"This copy is running from another location. Open the installed copy from Applications when you’re ready to switch.");
        [alert addButtonWithTitle:@"Show Installed Copy"];
        [alert addButtonWithTitle:@"Continue Here"];
        if ([alert runModal] == NSAlertFirstButtonReturn) {
            [NSWorkspace.sharedWorkspace activateFileViewerSelectingURLs:@[destination]];
        }
        return;
    }
    NSAlert *alert = make_alert(@"Install in Applications?",
        @"Copy this app to Applications so it stays available after you eject the disk image. Your current window will stay open.");
    [alert addButtonWithTitle:@"Copy to Applications"];
    [alert addButtonWithTitle:@"Continue Here"];
    if ([alert runModal] != NSAlertFirstButtonReturn) return;

    NSFileManager *files = NSFileManager.defaultManager;
    NSString *temporaryName = [NSString stringWithFormat:@".aorta-install-%@", NSUUID.UUID.UUIDString];
    NSURL *temporary = [applications_dir() URLByAppendingPathComponent:temporaryName isDirectory:YES];
    NSError *error = nil;
    if (![files createDirectoryAtURL:temporary withIntermediateDirectories:NO attributes:nil error:&error]) {
        show_message(@"Couldn’t install in Applications", error.localizedDescription);
        return;
    }
    NSURL *staged = [temporary URLByAppendingPathComponent:name isDirectory:YES];
    BOOL installed = [files copyItemAtURL:source toURL:staged error:&error] &&
        [files moveItemAtURL:staged toURL:destination error:&error];
    [files removeItemAtURL:temporary error:NULL];
    if (installed) {
        [NSWorkspace.sharedWorkspace activateFileViewerSelectingURLs:@[destination]];
    } else {
        show_message(@"Couldn’t install in Applications", error.localizedDescription);
    }
}

static BOOL stable_version(NSString *value) {
    if (!value.length) return NO;
    return [value rangeOfString:@"^[0-9]+\\.[0-9]+\\.[0-9]+$" options:NSRegularExpressionSearch].location != NSNotFound;
}

@interface AortaMacMenu : NSObject
- (void)installCLI:(id)sender;
- (void)copyDiagnostics:(id)sender;
- (void)checkForUpdates:(id)sender;
- (void)checkForUpdatesAutomatically;
@end

@implementation AortaMacMenu {
    BOOL _checking;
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

- (void)checkForUpdates:(id)sender {
    [self fetchReleaseInteractive:YES];
}

- (void)checkForUpdatesAutomatically {
    if (!in_applications() || is_nightly()) return;
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSTimeInterval now = NSDate.date.timeIntervalSince1970;
    NSTimeInterval last = [defaults doubleForKey:@"LastReleaseCheck"];
    if (last <= now && now - last < 24 * 60 * 60) return;
    [defaults setDouble:now forKey:@"LastReleaseCheck"];
    [self fetchReleaseInteractive:NO];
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
                    show_message(title, @"Run brew upgrade --cask aorta in Terminal.");
                } else {
                    NSAlert *alert = make_alert(title, @"Download the latest disk image and replace your copy in Applications.");
                    [alert addButtonWithTitle:@"Open Release Page"];
                    [alert addButtonWithTitle:@"Later"];
                    if ([alert runModal] == NSAlertFirstButtonReturn) {
                        [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:releasePage]];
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
