// Author: Yousef Alami - https://github.com/yousefalami
// Soragh replaces itself with a newer release from GitHub, if that one was signed with the author's key.
#import <Foundation/Foundation.h>

extern NSString *const VQProjectPage, *const VQAuthorPage;

void VQUpdateStart(void);      // looks once a day, unless the reader turned it off
void VQUpdateCheckNow(void);   // for the menu: also says when there is nothing new
BOOL VQUpdateAutomatic(void);
void VQUpdateSetAutomatic(BOOL on);
void VQUpdateWillQuit(void);   // starts the new version, if one was just installed

// What a release says about itself, or nil if the author's key did not sign it. See release/release.sh.
NSDictionary *VQUpdateRead(NSData *file);
// Puts the app inside a zip in place of `app`. Blocks; not for the main thread.
BOOL VQUpdateInstall(NSURL *zip, NSDictionary *release, NSURL *app, NSString **problem);
