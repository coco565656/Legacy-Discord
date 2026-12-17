//
//  ChatItemViewController.m
//  Discord Lite
//
//  Created by Collin Mistr on 11/1/21.
//  Copyright (c) 2021 dosdude1. All rights reserved.
//

#import "ChatItemViewController.h"
#import "DLLocalization.h"
#import "DLDarkMenu.h"
#import "DLThemes.h"
#import "DLDialog.h"
#import "DLPreferencesHandler.h"
#import "DLTwemojiRenderer.h"
#import <WebKit/WebKit.h>
#if LEGACY_DISCORD_UI_DIAGNOSTICS
#import "DLUIDiagnostics.h"
#endif

// Embed cards and their contents have no menu of their own, so a right-click
// anywhere on the row follows the official client and opens that message's
// context menu, which the row's background view (NSView_Events) owns.
static void DLForwardRightMouseDownToMessageRow(NSView *view, NSEvent *event) {
    NSView *ancestor = [view superview];
    while (ancestor && ![ancestor isKindOfClass:[NSView_Events class]]) ancestor = [ancestor superview];
    if (ancestor) [ancestor rightMouseDown:event];
}

@interface DLEmbedForwardingBox : NSBox
@end

@implementation DLEmbedForwardingBox
-(void)rightMouseDown:(NSEvent *)event {
    DLForwardRightMouseDownToMessageRow(self, event);
}
@end

@interface DLEmbedForwardingTextField : NSTextField
@end

@implementation DLEmbedForwardingTextField
-(void)rightMouseDown:(NSEvent *)event {
    DLForwardRightMouseDownToMessageRow(self, event);
}
@end

@interface DLEmbedForwardingImageView : NSImageView
@end

@implementation DLEmbedForwardingImageView
-(void)rightMouseDown:(NSEvent *)event {
    DLForwardRightMouseDownToMessageRow(self, event);
}
@end

NSString * const DLMessageActionBarDidShowNotification = @"DLMessageActionBarDidShowNotification";
NSString * const DLMessageActionBarDidHideNotification = @"DLMessageActionBarDidHideNotification";

static NSString *DLCustomEmojiURL(id emojiID, BOOL animated) {
    return [NSString stringWithFormat:@"https://cdn.discordapp.com/emojis/%@.%@?size=64&quality=lossless",
            emojiID, animated ? @"gif" : @"png"];
}

static NSString *DLStickerURL(NSDictionary *sticker) {
    id stickerID = [sticker objectForKey:@"id"];
    NSInteger formatType = [[sticker objectForKey:@"format_type"] integerValue];
    if (!stickerID || [stickerID isKindOfClass:[NSNull class]] || formatType == 3) {
        return nil;
    }
    if (formatType == 4) {
        return [NSString stringWithFormat:@"https://media.discordapp.net/stickers/%@.gif", stickerID];
    }
    return [NSString stringWithFormat:@"https://cdn.discordapp.com/stickers/%@.png", stickerID];
}

@interface ChatItemViewController ()
-(NSAttributedString *)displayAttributedContent;
-(DLServer *)authorServer;
-(CGFloat)messageContentHeight;
-(CGFloat)dateDividerHeight;
-(NSColor *)authorNameColor;
@end

@interface DLMessageActionButton : NSButton
@end

@interface DLReactionButton : NSButton {
    BOOL pointerInside;
    NSTrackingArea *hoverTrackingArea;
}
@end

@interface DLDateDividerView : NSView {
    NSString *title;
}
-(void)setTitle:(NSString *)inTitle;
@end

@implementation DLDateDividerView
-(void)setTitle:(NSString *)inTitle {
    if (title == inTitle) return;
    [title release];
    title = [inTitle copy];
    [self setNeedsDisplay:YES];
}
-(void)drawRect:(NSRect)dirtyRect {
    NSRect bounds = [self bounds];
    CGFloat scale = [[DLPreferencesHandler sharedInstance] messageDisplayScale];
    NSDictionary *attributes = [NSDictionary dictionaryWithObjectsAndKeys:
                                [NSFont boldSystemFontOfSize:MAX(9.0, round(10.0 * scale))], NSFontAttributeName,
                                [DLUtil nativeSecondaryTextColor], NSForegroundColorAttributeName, nil];
    NSSize textSize = [title length] ? [title sizeWithAttributes:attributes] : NSZeroSize;
    CGFloat lineY = floor(NSMidY(bounds));
    CGFloat left = 16.0;
    CGFloat right = NSWidth(bounds) - 14.0;
    CGFloat textX = floor(NSMidX(bounds) - textSize.width / 2.0);
    CGFloat gap = textSize.width > 0.0 ? 4.0 : 0.0;
    [[DLUtil nativeSelectionColor] set];
    NSRectFill(NSMakeRect(left, lineY, MAX(0.0, textX - gap - left), 1.0));
    CGFloat rightStart = textX + textSize.width + gap;
    NSRectFill(NSMakeRect(rightStart, lineY, MAX(0.0, right - rightStart), 1.0));
    if ([title length]) [title drawAtPoint:NSMakePoint(textX, floor(NSMidY(bounds) - textSize.height / 2.0)) withAttributes:attributes];
}
-(void)dealloc {
    [title release];
    [super dealloc];
}
@end

@implementation DLMessageActionButton

-(void)drawRect:(NSRect)dirtyRect {
    NSRect bounds = NSInsetRect([self bounds], 1.0, 1.0);
    NSBezierPath *background = [NSBezierPath bezierPathWithRoundedRect:bounds xRadius:5.0 yRadius:5.0];
    NSColor *fill = [[self cell] isHighlighted] ? [DLUtil nativeSelectionColor] : [NSColor clearColor];
    [fill set];
    [background fill];

    NSImage *image = [self image];
    if (image) {
        CGFloat side = MIN(18.0, MIN(NSWidth(bounds) - 6.0, NSHeight(bounds) - 6.0));
        NSRect imageRect = NSMakeRect(floor(NSMidX(bounds) - side / 2.0),
                                      floor(NSMidY(bounds) - side / 2.0), side, side);
        [image drawInRect:imageRect
                 fromRect:NSZeroRect
                operation:NSCompositeSourceOver
                 fraction:1.0
           respectFlipped:YES
                    hints:nil];
        return;
    }

    NSString *title = [self title] ? [self title] : @"";
    CGFloat fontSize = [title length] > 3 ? 11.0 : 14.0;
    NSDictionary *attributes = [NSDictionary dictionaryWithObjectsAndKeys:
                                [NSFont systemFontOfSize:fontSize], NSFontAttributeName,
                                [DLUtil nativePrimaryTextColor], NSForegroundColorAttributeName, nil];
    NSSize titleSize = [title sizeWithAttributes:attributes];
    [title drawAtPoint:NSMakePoint(floor(NSMidX(bounds) - titleSize.width / 2.0),
                                   floor(NSMidY(bounds) - titleSize.height / 2.0))
         withAttributes:attributes];
}

@end

@implementation DLReactionButton

-(void)updateTrackingAreas {
    [super updateTrackingAreas];
    if (hoverTrackingArea) {
        [self removeTrackingArea:hoverTrackingArea];
        [hoverTrackingArea release];
        hoverTrackingArea = nil;
    }
    if ([self window]) {
        NSTrackingAreaOptions options = NSTrackingMouseEnteredAndExited |
            NSTrackingActiveInKeyWindow | NSTrackingInVisibleRect;
        hoverTrackingArea = [[NSTrackingArea alloc] initWithRect:[self bounds]
            options:options owner:self userInfo:nil];
        [self addTrackingArea:hoverTrackingArea];
    }
}

-(void)mouseEntered:(NSEvent *)event {
    pointerInside = YES;
    [self setNeedsDisplay:YES];
}

-(void)mouseExited:(NSEvent *)event {
    pointerInside = NO;
    [self setNeedsDisplay:YES];
}

-(void)drawRect:(NSRect)dirtyRect {
    NSRect bounds = [self bounds];
    CGFloat scale = [[DLPreferencesHandler sharedInstance] messageDisplayScale];
    CGFloat radius = MIN(8.0 * scale, NSHeight(bounds) / 2.0);
    BOOL selected = [self state] == NSOnState;
    BOOL pressed = [[self cell] isHighlighted];
    NSColor *fill;
    NSColor *textColor;
    if (selected) {
        fill = [DLUtil nativeReactionMeBackgroundColor];
        textColor = [DLUtil nativeReactionMeTextColor];
    } else if (pointerInside || pressed) {
        fill = [DLUtil nativeReactionHoverBackgroundColor];
        textColor = [DLUtil nativePrimaryTextColor];
    } else {
        fill = [DLUtil nativeReactionBackgroundColor];
        textColor = [DLUtil nativeReactionTextColor];
    }

    NSBezierPath *pill = [NSBezierPath bezierPathWithRoundedRect:bounds xRadius:radius yRadius:radius];
    [fill setFill];
    [pill fill];
    if (selected) {
        NSRect borderRect = NSInsetRect(bounds, 0.5, 0.5);
        NSBezierPath *border = [NSBezierPath bezierPathWithRoundedRect:borderRect
                                                              xRadius:MAX(0.0, radius - 0.5)
                                                              yRadius:MAX(0.0, radius - 0.5)];
        [border setLineWidth:1.0];
        [[DLUtil nativeBlurpleColor] setStroke];
        [border stroke];
    }

    NSImage *image = [self image];
    NSString *title = [self title] ? [self title] : @"";
    NSFont *font = [self font] ? [self font] : [NSFont systemFontOfSize:12.0 * scale];
    NSDictionary *attributes = [NSDictionary dictionaryWithObjectsAndKeys:
                                font, NSFontAttributeName,
                                textColor, NSForegroundColorAttributeName, nil];
    NSSize textSize = [title length] ? [title sizeWithAttributes:attributes] : NSZeroSize;
    NSSize imageSize = image ? [image size] : NSZeroSize;
    CGFloat gap = (image && [title length]) ? 5.0 * scale : 0.0;
    CGFloat contentWidth = imageSize.width + gap + textSize.width;
    CGFloat x = floor(NSMidX(bounds) - contentWidth / 2.0);
    if (image) {
        NSRect imageRect = NSMakeRect(x, floor(NSMidY(bounds) - imageSize.height / 2.0),
                                      imageSize.width, imageSize.height);
        [image drawInRect:imageRect
                 fromRect:NSZeroRect
                operation:NSCompositeSourceOver
                 fraction:1.0
           respectFlipped:YES
                    hints:nil];
        x += imageSize.width + gap;
    }
    if ([title length]) {
        [title drawAtPoint:NSMakePoint(x, floor(NSMidY(bounds) - textSize.height / 2.0))
            withAttributes:attributes];
    }
}

-(void)dealloc {
    if (hoverTrackingArea) {
        [self removeTrackingArea:hoverTrackingArea];
        [hoverTrackingArea release];
    }
    [super dealloc];
}

@end

@implementation ChatItemViewController

const NSInteger ATTACHMENT_SPACING = 15;

+(CGFloat)AVATAR_RADIUS {
    return 20.0f * [[DLPreferencesHandler sharedInstance] messageDisplayScale];
}
+(CGFloat)REFERENCED_AVATAR_RADIUS {
    return 11.0f * [[DLPreferencesHandler sharedInstance] messageDisplayScale];
}

-(void)syncAvatarProfileButton {
    if (!avatarProfileButton || !avatarImageView || !insetView) {
        return;
    }
    [avatarProfileButton setFrame:[avatarImageView frame]];
    [avatarProfileButton setHidden:[avatarImageView isHidden]];
    [insetView addSubview:avatarProfileButton positioned:NSWindowAbove relativeTo:avatarImageView];
}

-(void)awakeFromNib {
    baseViewHeight = view.frame.size.height;
    //[insetView setBackgroundColor:[NSColor redColor]];
    [chatTextView setInsertionPointColor:[DLTextParser DEFAULT_TEXT_COLOR]];
    [chatTextView setBackgroundColor:[DLUtil nativeContentColor]];
    [chatTextView setSelectedTextAttributes:[NSDictionary dictionaryWithObjects:[NSArray arrayWithObjects:[DLUtil nativeSelectedTextColor], [DLTextParser DEFAULT_TEXT_HIGHLIGHT_COLOR], nil] forKeys:[NSArray arrayWithObjects:NSForegroundColorAttributeName, NSBackgroundColorAttributeName, nil]]];
    // Link colors come from the parsed text itself so that spoilers (links
    // that hide their text) are not recolored; only the cursor is shared.
    NSMutableDictionary *linkTextAttributes = [NSMutableDictionary dictionaryWithObject:[NSCursor pointingHandCursor]
                                                                                 forKey:NSCursorAttributeName];
    
    [chatTextView setLinkTextAttributes:linkTextAttributes];
    [chatTextView setEditable:NO];
    CGFloat displayScale = [[DLPreferencesHandler sharedInstance] messageDisplayScale];
    [chatTextView setFont:[NSFont systemFontOfSize:[[DLPreferencesHandler sharedInstance] chatFontSize] * displayScale]];
    [chatTextView setMenuDelegate:self];
    [chatTextView setDrawsBackground:NO];
    [chatTextView setDelegate:self];
    [view setBackgroundColor:[DLUtil nativeContentColor]];
    [insetView setBackgroundColor:[NSColor clearColor]];
    [usernameTextField setTextColor:[DLUtil nativePrimaryTextColor]];
    [usernameTextField setFont:[NSFont boldSystemFontOfSize:13 * displayScale]];
    [timestampTextField setTextColor:[DLUtil nativeSecondaryTextColor]];
    [timestampTextField setFont:[NSFont systemFontOfSize:11 * displayScale]];
    [timestampTextField setAlignment:NSLeftTextAlignment];
    // layoutMessageHeaderFields sizes both fields to their text. The nib's
    // flexible widths let a transient narrow row (e.g. while the Friends page
    // hid the chat) shrink them for good, clipping names and timestamps.
    [usernameTextField setAutoresizingMask:([usernameTextField autoresizingMask] & ~NSViewWidthSizable) | NSViewMaxXMargin];
    [timestampTextField setAutoresizingMask:([timestampTextField autoresizingMask] & ~(NSViewWidthSizable | NSViewMinXMargin)) | NSViewMaxXMargin];
    [editedInfoLabel setTextColor:[DLUtil nativeSecondaryTextColor]];
    [editedInfoLabel setHidden:YES];
    [editDismissInfoLabel setTextColor:[DLUtil nativeSecondaryTextColor]];
    [editDismissInfoLabel setStringValue:DLLocalizedString(@"Escape to cancel, return to save")];
    [referencedMessageTextField setTextColor:[DLUtil nativePrimaryTextColor]];
    reactionTextField = [[NSTextField alloc] initWithFrame:NSMakeRect(72, 3, view.frame.size.width - 88, 17)];
    [reactionTextField setAutoresizingMask:NSViewWidthSizable | NSViewMaxYMargin];
    [reactionTextField setEditable:NO];
    [reactionTextField setSelectable:NO];
    [reactionTextField setBordered:NO];
    [reactionTextField setDrawsBackground:NO];
    [reactionTextField setFont:[NSFont systemFontOfSize:12 * displayScale]];
    [reactionTextField setTextColor:[DLUtil nativeSecondaryTextColor]];
    [reactionTextField setToolTip:DLLocalizedString(@"Reactions and counts")];
    [reactionTextField setHidden:YES];
    [insetView addSubview:reactionTextField];
    reactionButtons = [[NSMutableArray alloc] init];
    embedViews = [[NSMutableArray alloc] init];
    embedsHeight = 0.0;
    stickerViews = [[NSMutableArray alloc] init];
    stickersHeight = 0.0;
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(cachedEmojiDidUpdate:) name:HTTPCacheDataDidUpdateNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(themeBackgroundsDidChange:) name:DLThemeGradientDidChangeNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(themeBackgroundsDidChange:) name:DLAppearanceThemeDidChangeNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(serverMembersDidUpdate:) name:DLServerMembersDidUpdateNotification object:nil];
    viewHasLoaded = NO;
    isEditing = NO;
    compactDisplay = NO;
    groupedMessageFollows = NO;

    NSRect avatarFrame = [avatarImageView frame];
    NSPoint avatarCenter = NSMakePoint(NSMidX(avatarFrame), NSMidY(avatarFrame));
    CGFloat avatarSide = round(40.0 * displayScale);
    avatarFrame = NSMakeRect(avatarCenter.x - avatarSide / 2.0, avatarCenter.y - avatarSide / 2.0, avatarSide, avatarSide);
    [avatarImageView setFrame:avatarFrame];
    avatarProfileButton = [[NSButton alloc] initWithFrame:avatarFrame];
    [avatarProfileButton setBordered:NO];
    [avatarProfileButton setRefusesFirstResponder:YES];
    [avatarProfileButton setTitle:@""];
    [avatarProfileButton setToolTip:DLLocalizedString(@"View profile")];
    [avatarProfileButton setTarget:self];
    [avatarProfileButton setAction:@selector(showAuthorProfile:)];
    [avatarProfileButton setButtonType:NSMomentaryChangeButton];
    [avatarProfileButton sendActionOn:NSLeftMouseUpMask];
    [insetView addSubview:avatarProfileButton positioned:NSWindowAbove relativeTo:avatarImageView];
    NSRect referencedAvatarFrame = [referencedMessageAvatarImageView frame];
    NSPoint referencedCenter = NSMakePoint(NSMidX(referencedAvatarFrame), NSMidY(referencedAvatarFrame));
    CGFloat referencedSide = round(22.0 * displayScale);
    referencedAvatarFrame = NSMakeRect(referencedCenter.x - referencedSide / 2.0, referencedCenter.y - referencedSide / 2.0, referencedSide, referencedSide);
    [referencedMessageAvatarImageView setFrame:referencedAvatarFrame];
    
    [insetView setDelegate:self];
    
    contextMenu = [[NSMenu alloc] init];

    messageActionBar = [[NSView alloc] initWithFrame:NSMakeRect(NSWidth([insetView bounds]) - 196, NSHeight([insetView bounds]) - 31, 188, 30)];
    [messageActionBar setAutoresizingMask:NSViewMinXMargin | NSViewMinYMargin];
    [messageActionBar setHidden:YES];
    [self rebuildMessageActionBar];

    reactionMenu = [[NSMenu alloc] initWithTitle:DLLocalizedString(@"Add Reaction")];
    
    /*NSMenuItem *copySelectionItem = [[NSMenuItem alloc] initWithTitle:@"Copy" action:@selector(copySelectedMessageContent) keyEquivalent:@""];
    [copySelectionItem setTarget:self];
    [contextMenu addItem:copySelectionItem];
    [copySelectionItem release];
    
    [contextMenu addItem:[NSMenuItem separatorItem]];*/
    
    editItem = [[NSMenuItem alloc] initWithTitle:DLLocalizedString(@"Edit Message") action:@selector(beginEditingContent) keyEquivalent:@""];
    [editItem setTarget:self];
    
    deleteItem = [[NSMenuItem alloc] initWithTitle:DLLocalizedString(@"Delete Message") action:@selector(beginDeletingMessage) keyEquivalent:@""];
    [deleteItem setTarget:self];
    
}

-(CGFloat)headerSpacing {
    CGFloat scale = [[DLPreferencesHandler sharedInstance] messageDisplayScale];
    return compactDisplay ? MAX(3.0, round(4.0 * scale)) : MAX(46.0, round(50.0 * scale));
}

-(void)layoutMessageHeaderFields {
    if (!usernameTextField || !timestampTextField || compactDisplay) {
        return;
    }
    CGFloat left = NSMinX([usernameTextField frame]);
    CGFloat availableWidth = MAX(0.0, NSWidth([insetView bounds]) - left - 12.0);
    NSDictionary *timestampAttributes = [NSDictionary dictionaryWithObject:[timestampTextField font]
                                                                     forKey:NSFontAttributeName];
    // Measure with the cell so its internal text inset and inline Twemoji
    // attachments are included; the plain string size was a few points short
    // and truncated names that fit.
    CGFloat usernameWidth = ceil([[usernameTextField cell] cellSizeForBounds:NSMakeRect(0.0, 0.0, 10000.0, NSHeight([usernameTextField frame]))].width) + 2.0;
    CGFloat timestampWidth = ceil([[timestampTextField stringValue] sizeWithAttributes:timestampAttributes].width) + 5.0;
    // A partial date is misleading. Preserve space for the author and show the
    // timestamp only when its complete text fits alongside that name.
    CGFloat minimumNameWidth = MIN(usernameWidth, 100.0 * [[DLPreferencesHandler sharedInstance] messageDisplayScale]);
    BOOL showTimestamp = availableWidth >= minimumNameWidth + timestampWidth + 5.0;
    [timestampTextField setHidden:!showTimestamp];
    if (!showTimestamp) timestampWidth = 0.0;
    usernameWidth = MIN(usernameWidth, MAX(0.0, availableWidth - timestampWidth - (showTimestamp ? 5.0 : 0.0)));
    [usernameTextField setToolTip:[NSString stringWithFormat:@"%@ — %@", [[representedObject author] globalName], [timestampTextField stringValue]]];

    NSRect usernameFrame = [usernameTextField frame];
    usernameFrame.size.width = usernameWidth;
    [usernameTextField setFrame:usernameFrame];

    NSRect timestampFrame = [timestampTextField frame];
    timestampFrame.origin.x = NSMaxX(usernameFrame) + 5.0;
    timestampFrame.size.width = timestampWidth;
    [timestampTextField setFrame:timestampFrame];
}

-(void)refreshMessageHeaderLayout {
    [self layoutMessageHeaderFields];
}

-(CGFloat)contentBottomPadding {
    if (compactDisplay) {
        return 0.0;
    }
    CGFloat scale = [[DLPreferencesHandler sharedInstance] messageDisplayScale];
    return groupedMessageFollows ? MAX(3.0, round(4.0 * scale)) : round(16.0 * scale);
}

-(CGFloat)reactionViewHeight {
    if (![reactionButtons count]) return 0.0;
    CGFloat scale = [[DLPreferencesHandler sharedInstance] messageDisplayScale];
    CGFloat rowHeight = MAX(19.0, round(22.0 * scale));
    CGFloat maximumX = NSWidth([view bounds]) - 12.0;
    CGFloat availableWidth = MAX(1.0, maximumX - 72.0);
    CGFloat x = 72.0;
    NSInteger row = 0;
    for (NSButton *button in reactionButtons) {
        NSDictionary *attributes = [NSDictionary dictionaryWithObject:[button font] forKey:NSFontAttributeName];
        CGFloat naturalWidth = ceil([[button title] sizeWithAttributes:attributes].width)
            + ([button image] ? 38.0 : 20.0);
        CGFloat width = MIN(availableWidth, MAX(42.0, naturalWidth));
        if (x > 72.0 && x + width > maximumX) { row++; x = 72.0; }
        [button setFrame:NSMakeRect(x, row * rowHeight + 1.0, width, rowHeight - 1.0)];
        x += width + 4.0;
    }
    CGFloat height = (row + 1) * rowHeight;
    for (NSButton *button in reactionButtons) {
        NSRect frame = [button frame];
        frame.origin.y = height - NSMaxY(frame) + 1.0;
        [button setFrame:frame];
    }
    return height;
}

-(CGFloat)dateDividerHeight {
    return dateDividerDate ? MAX(24.0, round(28.0 * [[DLPreferencesHandler sharedInstance] messageDisplayScale])) : 0.0;
}

-(CGFloat)expectedHeight {
    return [self messageContentHeight] + [self dateDividerHeight];
}

// Height of the message itself, excluding the day divider above it. Layout
// inside insetView is computed from this value.
-(CGFloat)messageContentHeight {
    CGFloat textViewHeight = 0;
    if ([[representedObject content] length] > 0 || [representedObject isForwarded]) {
        // Lay the text out at the current width before measuring. A text view
        // that had not laid out yet (or still had the nib's width) reported a
        // one-line height, and the row clipped the rest of the message.
        if (!jumboEmojiDisplay) {
            [[chatTextView layoutManager] ensureLayoutForTextContainer:[chatTextView textContainer]];
            [chatTextView sizeToFit];
        }
        textViewHeight = chatTextView.frame.size.height;
    }
    CGFloat height = [self headerSpacing];
    height += textViewHeight;
    BOOL hasReactions = [[[representedObject reactionSummary] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] length] > 0;
    if (hasReactions) {
        height += [self reactionViewHeight];
    }
    CGFloat attachmentsHeight = 0;
    NSEnumerator *e = [[representedObject attachments] objectEnumerator];
    DLAttachment *attachment;
    while (attachment = [e nextObject]) {
        attachmentsHeight += [attachment scaledHeight] + ATTACHMENT_SPACING;
    }
    NSRect frame = chatTextView.frame;
    frame.origin.y = attachmentsHeight + embedsHeight + stickersHeight + [self contentBottomPadding] + (hasReactions ? [self reactionViewHeight] : 0);
    frame.size.height = textViewHeight;
    [chatTextView setFrame:frame];
    height += attachmentsHeight;
    height += embedsHeight;
    height += stickersHeight;
    if ([representedObject referencedMessage]) {
        height += referencedMessageView.frame.size.height;
    }
    if (!compactDisplay) {
        // A message without text (an attachment-only or empty message) still
        // needs room for the avatar beside its header.
        CGFloat scale = [[DLPreferencesHandler sharedInstance] messageDisplayScale];
        height = MAX(height, [self headerSpacing] + round(18.0 * scale));
    }
    return height;
}

-(NSString *)reactionIdentifierForReaction:(NSDictionary *)reaction {
    NSDictionary *emoji = [reaction objectForKey:@"emoji"];
    NSString *name = [emoji objectForKey:@"name"];
    id emojiID = [emoji objectForKey:@"id"];
    if (!name || [name isKindOfClass:[NSNull class]]) {
        return nil;
    }
    if (emojiID && ![emojiID isKindOfClass:[NSNull class]]) {
        return [NSString stringWithFormat:@"%@:%@", name, emojiID];
    }
    return name;
}

-(NSDictionary *)reactionForIdentifier:(NSString *)identifier {
    NSEnumerator *enumerator = [[representedObject reactions] objectEnumerator];
    NSDictionary *reaction;
    while (reaction = [enumerator nextObject]) {
        if ([[self reactionIdentifierForReaction:reaction] isEqualToString:identifier]) {
            return reaction;
        }
    }
    return nil;
}

-(BOOL)isCustomEmojiAnimated:(id)emojiID {
    if (!emojiID || [emojiID isKindOfClass:[NSNull class]]) {
        return NO;
    }
    NSEnumerator *reactionEnumerator = [[representedObject reactions] objectEnumerator];
    NSDictionary *reaction;
    while (reaction = [reactionEnumerator nextObject]) {
        NSDictionary *emoji = [reaction objectForKey:@"emoji"];
        if ([[emoji objectForKey:@"id"] isEqual:emojiID]) {
            return [[emoji objectForKey:@"animated"] boolValue];
        }
    }
    NSEnumerator *emojiEnumerator = [[[[DLController sharedInstance] selectedServer] emojis] objectEnumerator];
    NSDictionary *emoji;
    while (emoji = [emojiEnumerator nextObject]) {
        if ([[emoji objectForKey:@"id"] isEqual:emojiID]) {
            return [[emoji objectForKey:@"animated"] boolValue];
        }
    }
    return NO;
}

-(BOOL)advanceAnimatedImage:(NSImage *)image {
    BOOL advanced = NO;
    NSEnumerator *representationEnumerator = [[image representations] objectEnumerator];
    NSImageRep *representation;
    while (representation = [representationEnumerator nextObject]) {
        if (![representation isKindOfClass:[NSBitmapImageRep class]]) {
            continue;
        }
        NSBitmapImageRep *bitmap = (NSBitmapImageRep *)representation;
        NSInteger frameCount = [[bitmap valueForProperty:NSImageFrameCount] integerValue];
        if (frameCount <= 1) {
            continue;
        }
        NSInteger currentFrame = [[bitmap valueForProperty:NSImageCurrentFrame] integerValue];
        [bitmap setProperty:NSImageCurrentFrame withValue:[NSNumber numberWithInteger:(currentFrame + 1) % frameCount]];
        advanced = YES;
    }
    return advanced;
}

-(BOOL)advanceAnimatedEmojiAttachments {
    BOOL advanced = NO;
    NSAttributedString *content = [chatTextView textStorage];
    NSUInteger location = 0;
    while (location < [content length]) {
        NSRange effectiveRange = NSMakeRange(location, 1);
        NSTextAttachment *attachment = [content attribute:NSAttachmentAttributeName atIndex:location effectiveRange:&effectiveRange];
        if (attachment && [[attachment attachmentCell] respondsToSelector:@selector(image)]) {
            NSImage *image = [(NSTextAttachmentCell *)[attachment attachmentCell] image];
            advanced = [self advanceAnimatedImage:image] || advanced;
        }
        NSUInteger nextLocation = NSMaxRange(effectiveRange);
        location = nextLocation > location ? nextLocation : location + 1;
    }
    return advanced;
}

-(BOOL)containsAnimatedEmojiAttachments {
    NSAttributedString *content = [chatTextView textStorage];
    NSUInteger location = 0;
    while (location < [content length]) {
        NSRange effectiveRange = NSMakeRange(location, 1);
        NSTextAttachment *attachment = [content attribute:NSAttachmentAttributeName atIndex:location effectiveRange:&effectiveRange];
        if (attachment && [[attachment attachmentCell] respondsToSelector:@selector(image)]) {
            NSImage *image = [(NSTextAttachmentCell *)[attachment attachmentCell] image];
            NSEnumerator *representationEnumerator = [[image representations] objectEnumerator];
            NSImageRep *representation;
            while (representation = [representationEnumerator nextObject]) {
                if ([representation isKindOfClass:[NSBitmapImageRep class]] &&
                    [[(NSBitmapImageRep *)representation valueForProperty:NSImageFrameCount] integerValue] > 1) {
                    return YES;
                }
            }
        }
        NSUInteger nextLocation = NSMaxRange(effectiveRange);
        location = nextLocation > location ? nextLocation : location + 1;
    }
    return NO;
}

-(void)animatedEmojiTimerDidFire:(NSTimer *)timer {
    if (![self.view window] || NSIsEmptyRect([chatTextView visibleRect])) {
        return;
    }
    BOOL advanced = [self advanceAnimatedEmojiAttachments];
    NSEnumerator *buttonEnumerator = [reactionButtons objectEnumerator];
    NSButton *button;
    while (button = [buttonEnumerator nextObject]) {
        if ([self advanceAnimatedImage:[button image]]) {
            [button setNeedsDisplay:YES];
            advanced = YES;
        }
    }
    if (advanced) {
        [chatTextView setNeedsDisplay:YES];
    }
}

-(void)refreshAnimatedEmojiTimer {
    [self stopAnimatedEmojiPlayback];
    if ([[DLPreferencesHandler sharedInstance] autoplayAnimatedEmoji] && [self containsAnimatedEmojiAttachments]) {
        animatedEmojiTimer = [[NSTimer scheduledTimerWithTimeInterval:0.08
            target:self selector:@selector(animatedEmojiTimerDidFire:) userInfo:nil repeats:YES] retain];
    }
}

-(void)stopAnimatedEmojiPlayback {
    [animatedEmojiTimer invalidate];
    [animatedEmojiTimer release];
    animatedEmojiTimer = nil;
}

-(void)updateJumboEmojiLayout {
    BOOL shouldUseJumbo = [DLTextParser isEmojiOnlyMessage:representedObject];
    CGFloat displayScale = [[DLPreferencesHandler sharedInstance] messageDisplayScale];
    NSRect frame = [chatTextView frame];
    if (shouldUseJumbo) {
        frame.size.height = ceil(60.0 * displayScale);
    } else if (jumboEmojiDisplay) {
        frame.size.height = ceil(18.0 * displayScale);
    }
    jumboEmojiDisplay = shouldUseJumbo;
    [chatTextView setFrame:frame];
}

-(void)updateReactionMenu {
    [reactionMenu removeAllItems];
    NSMutableArray *identifiers = [NSMutableArray arrayWithObjects:@"👍", @"❤️", @"😂", @"🎉", @"👀", nil];
    NSMutableDictionary *labels = [NSMutableDictionary dictionary];
    NSEnumerator *enumerator = [[representedObject reactions] objectEnumerator];
    NSDictionary *reaction;
    while (reaction = [enumerator nextObject]) {
        NSString *identifier = [self reactionIdentifierForReaction:reaction];
        if (!identifier) {
            continue;
        }
        NSDictionary *emoji = [reaction objectForKey:@"emoji"];
        NSString *label = ([emoji objectForKey:@"id"] && ![[emoji objectForKey:@"id"] isKindOfClass:[NSNull class]])
            ? [NSString stringWithFormat:@":%@:", [emoji objectForKey:@"name"]]
            : [emoji objectForKey:@"name"];
        [labels setObject:label forKey:identifier];
        if (![identifiers containsObject:identifier]) {
            [identifiers addObject:identifier];
        }
    }

    enumerator = [identifiers objectEnumerator];
    NSString *identifier;
    while (identifier = [enumerator nextObject]) {
        reaction = [self reactionForIdentifier:identifier];
        BOOL reactedByMe = [[reaction objectForKey:@"me"] boolValue];
        NSString *label = [labels objectForKey:identifier] ? [labels objectForKey:identifier] : identifier;
        NSString *title = [NSString stringWithFormat:DLLocalizedString(reactedByMe ? DLLocalizedString(@"Remove %@") : DLLocalizedString(@"Add %@")), label];
        NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:title action:@selector(toggleReaction:) keyEquivalent:@""];
        [item setTarget:self];
        [item setRepresentedObject:identifier];
        [item setState:reactedByMe ? NSOnState : NSOffState];
        NSDictionary *emoji = [reaction objectForKey:@"emoji"];
        id emojiID = [emoji objectForKey:@"id"];
        if (emojiID && ![emojiID isKindOfClass:[NSNull class]]) {
            NSString *emojiURL = DLCustomEmojiURL(emojiID, [[emoji objectForKey:@"animated"] boolValue]);
            NSData *cachedData = [[HTTPCache sharedInstance] cachedDataForURL:emojiURL];
            if (cachedData) {
                NSImage *image = [[[NSImage alloc] initWithData:cachedData] autorelease];
                [image setSize:NSMakeSize(16, 16)];
                [item setImage:image];
            }
        } else {
            [item setTitle:[NSString stringWithFormat:DLLocalizedString(reactedByMe ? DLLocalizedString(@"Remove %@") : DLLocalizedString(@"Add %@")),
                            [DLTwemojiRenderer displayNameForEmoji:identifier]]];
            [item setImage:[DLTwemojiRenderer imageForEmoji:identifier size:16.0]];
        }
        [reactionMenu addItem:item];
        [item release];
    }
}

-(NSAttributedString *)attributedReactionSummary {
    CGFloat displayScale = [[DLPreferencesHandler sharedInstance] messageDisplayScale];
    NSMutableAttributedString *summary = [[[NSMutableAttributedString alloc] init] autorelease];
    NSEnumerator *enumerator = [[representedObject reactions] objectEnumerator];
    NSDictionary *reaction;
    while (reaction = [enumerator nextObject]) {
        if ([summary length] > 0) {
            [summary appendAttributedString:[[[NSAttributedString alloc] initWithString:@"   "] autorelease]];
        }
        NSDictionary *emoji = [reaction objectForKey:@"emoji"];
        NSString *name = [emoji objectForKey:@"name"];
        id emojiID = [emoji objectForKey:@"id"];
        BOOL appendedImage = NO;
        if (emojiID && ![emojiID isKindOfClass:[NSNull class]]) {
            NSString *emojiURL = DLCustomEmojiURL(emojiID, [[emoji objectForKey:@"animated"] boolValue]);
            NSData *cachedData = [[HTTPCache sharedInstance] cachedDataForURL:emojiURL];
            if (cachedData) {
                NSImage *image = [[[NSImage alloc] initWithData:cachedData] autorelease];
                [image setSize:NSMakeSize(16 * displayScale, 16 * displayScale)];
                NSTextAttachmentCell *cell = [[[NSTextAttachmentCell alloc] initImageCell:image] autorelease];
                NSTextAttachment *attachment = [[[NSTextAttachment alloc] init] autorelease];
                [attachment setAttachmentCell:cell];
                [summary appendAttributedString:[NSAttributedString attributedStringWithAttachment:attachment]];
                appendedImage = YES;
            }
        } else {
            NSImage *image = [DLTwemojiRenderer imageForEmoji:name size:16 * displayScale];
            if (image) {
                NSTextAttachmentCell *cell = [[[NSTextAttachmentCell alloc] initImageCell:image] autorelease];
                NSTextAttachment *attachment = [[[NSTextAttachment alloc] init] autorelease];
                [attachment setAttachmentCell:cell];
                [summary appendAttributedString:[NSAttributedString attributedStringWithAttachment:attachment]];
                appendedImage = YES;
            }
        }
        NSString *label = appendedImage ? @"" : ((emojiID && ![emojiID isKindOfClass:[NSNull class]]) ? [NSString stringWithFormat:@":%@:", name] : [DLTwemojiRenderer displayNameForEmoji:name]);
        NSString *countText = [NSString stringWithFormat:@"%@%@%@", label, [label length] > 0 ? @" " : @"", [reaction objectForKey:@"count"]];
        [summary appendAttributedString:[[[NSAttributedString alloc] initWithString:countText] autorelease]];
    }
    if ([summary length] > 0) {
        [summary addAttribute:NSFontAttributeName value:[NSFont systemFontOfSize:12 * displayScale] range:NSMakeRange(0, [summary length])];
        [summary addAttribute:NSForegroundColorAttributeName value:[DLUtil nativeSecondaryTextColor] range:NSMakeRange(0, [summary length])];
    }
    return summary;
}

-(void)rebuildReactionButtons {
    CGFloat displayScale = [[DLPreferencesHandler sharedInstance] messageDisplayScale];
    NSEnumerator *oldButtonEnumerator = [reactionButtons objectEnumerator];
    NSButton *oldButton;
    while (oldButton = [oldButtonEnumerator nextObject]) {
        [oldButton removeFromSuperview];
    }
    [reactionButtons removeAllObjects];
    if (![[DLPreferencesHandler sharedInstance] showReactions]) return;

    NSEnumerator *enumerator = [[representedObject reactions] objectEnumerator];
    NSDictionary *reaction;
    while (reaction = [enumerator nextObject]) {
        NSString *identifier = [self reactionIdentifierForReaction:reaction];
        if (!identifier) {
            continue;
        }
        NSDictionary *emoji = [reaction objectForKey:@"emoji"];
        NSString *name = [emoji objectForKey:@"name"];
        id emojiID = [emoji objectForKey:@"id"];
        NSString *count = [NSString stringWithFormat:@"%@", [reaction objectForKey:@"count"]];
        NSImage *emojiImage = nil;
        NSString *title = nil;
        if (emojiID && ![emojiID isKindOfClass:[NSNull class]]) {
            NSString *emojiURL = DLCustomEmojiURL(emojiID, [[emoji objectForKey:@"animated"] boolValue]);
            NSData *cachedData = [[HTTPCache sharedInstance] cachedDataForURL:emojiURL];
            if (cachedData) {
                emojiImage = [[[NSImage alloc] initWithData:cachedData] autorelease];
                [emojiImage setSize:NSMakeSize(16 * displayScale, 16 * displayScale)];
                title = count;
            } else {
                title = [NSString stringWithFormat:@":%@: %@", name, count];
            }
        } else {
            emojiImage = [DLTwemojiRenderer imageForEmoji:name size:16 * displayScale];
            title = emojiImage ? count : [NSString stringWithFormat:@"%@ %@", [DLTwemojiRenderer displayNameForEmoji:name], count];
        }

        NSButton *button = [[DLReactionButton alloc] initWithFrame:NSZeroRect];
        [button setAutoresizingMask:NSViewMaxYMargin];
        [button setBordered:NO];
        [button setButtonType:NSPushOnPushOffButton];
        [button setFont:[NSFont systemFontOfSize:12 * displayScale]];
        [button setTitle:title];
        [[button cell] setLineBreakMode:NSLineBreakByTruncatingTail];
        if (emojiImage) {
            [button setImage:emojiImage];
            [button setImagePosition:NSImageLeft];
        }
        BOOL reactedByMe = [[reaction objectForKey:@"me"] boolValue];
        [button setState:reactedByMe ? NSOnState : NSOffState];
        [button setToolTip:reactedByMe ? DLLocalizedString(@"Remove reaction") : DLLocalizedString(@"Add reaction")];
        [[button cell] setRepresentedObject:identifier];
        [button setTarget:self];
        [button setAction:@selector(quickReaction:)];
        [insetView addSubview:button];
        [reactionButtons addObject:button];
        [button release];
    }
    [self reactionViewHeight];
    [reactionTextField setHidden:YES];
}

-(void)toggleReaction:(NSMenuItem *)sender {
    NSString *identifier = [sender representedObject];
    NSDictionary *reaction = [self reactionForIdentifier:identifier];
    NSDictionary *emoji = [reaction objectForKey:@"emoji"];
    if (!emoji) {
        emoji = [NSDictionary dictionaryWithObject:identifier forKey:@"name"];
    }

    [self toggleReactionWithEmoji:emoji];
}

-(void)toggleReactionWithEmoji:(NSDictionary *)emoji {
    NSString *name = [emoji objectForKey:@"name"];
    id emojiID = [emoji objectForKey:@"id"];
    NSString *identifier = (emojiID && ![emojiID isKindOfClass:[NSNull class]]) ? [NSString stringWithFormat:@"%@:%@", name, emojiID] : name;
    NSDictionary *reaction = [self reactionForIdentifier:identifier];
    BOOL removing = [[reaction objectForKey:@"me"] boolValue];
    [representedObject applyReactionEmoji:emoji added:!removing byCurrentUser:YES];
    if (removing) {
        [[DLController sharedInstance] removeReactionWithEmoji:identifier fromMessage:representedObject];
    } else {
        [[DLController sharedInstance] addReactionWithEmoji:identifier toMessage:representedObject];
    }
    NSMutableArray *recent = [NSMutableArray arrayWithArray:[[NSUserDefaults standardUserDefaults] objectForKey:@"recentReactionEmoji"] ? [[NSUserDefaults standardUserDefaults] objectForKey:@"recentReactionEmoji"] : [NSArray array]];
    [recent removeObject:identifier];
    [recent insertObject:identifier atIndex:0];
    while ([recent count] > 3) {
        [recent removeLastObject];
    }
    [[NSUserDefaults standardUserDefaults] setObject:recent forKey:@"recentReactionEmoji"];
    [self rebuildMessageActionBar];
}

-(void)quickReaction:(NSButton *)sender {
    // The action bar is rebuilt below, which removes and releases this very
    // button while AppKit is still tracking its click. Keep it alive until the
    // current event finishes.
    [[sender retain] autorelease];
    NSString *identifier = [[sender cell] representedObject];
    NSRange separator = [identifier rangeOfString:@":" options:NSBackwardsSearch];
    NSDictionary *emoji;
    if (separator.location != NSNotFound) {
        emoji = [NSDictionary dictionaryWithObjectsAndKeys:[identifier substringToIndex:separator.location], @"name", [identifier substringFromIndex:separator.location + 1], @"id", nil];
    } else {
        emoji = [NSDictionary dictionaryWithObject:identifier forKey:@"name"];
    }
    [self toggleReactionWithEmoji:emoji];
    if ([sender superview] != messageActionBar) {
        [self populateMessageActionBar:[sender superview]];
        [[NSNotificationCenter defaultCenter] postNotificationName:DLMessageActionBarDidShowNotification object:self];
    }
}

-(void)showReactionPicker:(id)sender {
    [delegate chatView:self showReactionPickerRelativeToView:(NSView *)sender];
}

// The hover toolbar shown on screen is ChatScrollView's shared bar, which it
// repopulates itself. This controller's own bar never joins a window; tearing
// down its tooltip buttons from an emoji-cache notification crashed on 10.6
// (-[NSControl _setWindow:] messaging freed tracking state), so it is only
// rebuilt while it is actually on screen.
-(void)rebuildMessageActionBar {
    if (![messageActionBar window]) return;
    [self populateMessageActionBar:messageActionBar];
}

-(NSArray *)recentReactionIdentifiers {
    NSMutableArray *recent = [NSMutableArray array];
    NSArray *savedRecent = [[NSUserDefaults standardUserDefaults] objectForKey:@"recentReactionEmoji"];
    if ([savedRecent isKindOfClass:[NSArray class]]) {
        [recent addObjectsFromArray:savedRecent];
    }
    NSArray *fallback = [NSArray arrayWithObjects:@"👍", @"❤️", @"😂", nil];
    NSEnumerator *fallbackEnumerator = [fallback objectEnumerator];
    NSString *fallbackIdentifier;
    while ([recent count] < 3 && (fallbackIdentifier = [fallbackEnumerator nextObject])) {
        if (![recent containsObject:fallbackIdentifier]) {
            [recent addObject:fallbackIdentifier];
        }
    }
    return recent;
}

// When the bar already shows the same reactions, only fill in custom emoji
// images that finished downloading. Removing buttons under the mouse (or
// mid-click) is what makes AppKit message freed tracking state.
-(BOOL)refreshMessageActionBarImagesInPlace:(NSView *)actionBar {
    NSArray *recent = [self recentReactionIdentifiers];
    NSMutableArray *quickButtons = [NSMutableArray array];
    NSEnumerator *enumerator = [[actionBar subviews] objectEnumerator];
    NSView *subview;
    while (subview = [enumerator nextObject]) {
        if (![subview isKindOfClass:[NSButton class]] || [(NSButton *)subview action] != @selector(quickReaction:)) continue;
        if ([(NSButton *)subview target] != self) return NO;
        [quickButtons addObject:subview];
    }
    if ([quickButtons count] == 0 || [quickButtons count] > [recent count]) return NO;
    NSUInteger index;
    for (index = 0; index < [quickButtons count]; index++) {
        NSButton *button = [quickButtons objectAtIndex:index];
        NSString *identifier = [recent objectAtIndex:index];
        if (![[[button cell] representedObject] isEqual:identifier]) return NO;
        if ([button image]) continue;
        NSRange separator = [identifier rangeOfString:@":" options:NSBackwardsSearch];
        if (separator.location == NSNotFound) continue;
        NSString *emojiID = [identifier substringFromIndex:separator.location + 1];
        NSData *data = [[HTTPCache sharedInstance] cachedDataForURL:DLCustomEmojiURL(emojiID, [self isCustomEmojiAnimated:emojiID])];
        if (!data) continue;
        NSImage *image = [[[NSImage alloc] initWithData:data] autorelease];
        [image setSize:NSMakeSize(18, 18)];
        [button setTitle:@""];
        [button setImage:image];
        [button setImagePosition:NSImageOnly];
        [button setNeedsDisplay:YES];
    }
    return YES;
}

-(void)refreshMessageActionBar:(NSView *)actionBar {
    if (!actionBar) return;
    if (![self refreshMessageActionBarImagesInPlace:actionBar]) {
        [self populateMessageActionBar:actionBar];
    }
}

-(void)populateMessageActionBar:(NSView *)actionBar {
    if (!actionBar) {
        return;
    }
    NSArray *subviews = [[actionBar subviews] copy];
    NSEnumerator *subviewEnumerator = [subviews objectEnumerator];
    NSView *subview;
    while (subview = [subviewEnumerator nextObject]) {
        [subview removeFromSuperview];
    }
    [subviews release];
    NSArray *recent = [self recentReactionIdentifiers];
    NSView *barParent = [actionBar superview];
    // Fixed part: Add Reaction and Reply icon buttons (34pt each), like the
    // official hover toolbar.
    CGFloat fixedWidth = 68.0;
    CGFloat availableWidth = MAX(fixedWidth, NSWidth([(barParent ? barParent : view) bounds]) - 8.0);
    NSInteger recentCount = MIN(3, MAX(0, (NSInteger)((availableWidth - fixedWidth) / 34.0)));
    [actionBar setFrameSize:NSMakeSize(fixedWidth + recentCount * 34.0, 30.0)];
    CGFloat x = 0;
    for (NSInteger index = 0; index < recentCount; index++) {
        NSString *identifier = [recent objectAtIndex:index];
        NSButton *button = [[DLMessageActionButton alloc] initWithFrame:NSMakeRect(x, 1, 34, 28)];
        [button setBordered:NO];
        [button setRefusesFirstResponder:YES];
        [button setFont:[NSFont systemFontOfSize:14]];
        [[button cell] setRepresentedObject:identifier];
        [button setTarget:self];
        [button setAction:@selector(quickReaction:)];
        NSRange separator = [identifier rangeOfString:@":" options:NSBackwardsSearch];
        if (separator.location == NSNotFound) {
            NSImage *image = [DLTwemojiRenderer imageForEmoji:identifier size:18.0];
            if (image) {
                [button setImage:image];
                [button setImagePosition:NSImageOnly];
            } else {
                [button setTitle:@"?"];
            }
        } else {
            NSString *emojiID = [identifier substringFromIndex:separator.location + 1];
            NSString *emojiURL = DLCustomEmojiURL(emojiID, [self isCustomEmojiAnimated:emojiID]);
            NSData *data = [[HTTPCache sharedInstance] cachedDataForURL:emojiURL];
            if (data) {
                NSImage *image = [[[NSImage alloc] initWithData:data] autorelease];
                [image setSize:NSMakeSize(18, 18)];
                [button setImage:image];
                [button setImagePosition:NSImageOnly];
            } else {
                [button setTitle:@":"];
                if ([[HTTPCache sharedInstance] beginLoadingURL:emojiURL]) {
                    AsyncHTTPGetRequest *request = [[AsyncHTTPGetRequest alloc] init];
                    [request setDelegate:self];
                    [request setUrl:emojiURL];
                    [request setCached:YES];
                    [request start];
                }
            }
        }
        [actionBar addSubview:button];
        [button release];
        x += 34;
    }
    NSButton *pickerButton = [[DLMessageActionButton alloc] initWithFrame:NSMakeRect(x, 1, 34, 28)];
    [pickerButton setBordered:NO];
    [pickerButton setRefusesFirstResponder:YES];
    [pickerButton setTitle:@"+"];
    [pickerButton setToolTip:DLLocalizedString(@"Add reaction")];
    [pickerButton setTarget:self];
    [pickerButton setAction:@selector(showReactionPicker:)];
    [actionBar addSubview:pickerButton];
    [pickerButton release];
    NSButton *replyButton = [[DLMessageActionButton alloc] initWithFrame:NSMakeRect(x + 34.0, 1, 34, 28)];
    [replyButton setBordered:NO];
    [replyButton setRefusesFirstResponder:YES];
    [replyButton setTitle:@"\u21A9"];
    [replyButton setToolTip:DLLocalizedString(@"Reply")];
    [replyButton setTarget:self];
    [replyButton setAction:@selector(addReply)];
    [actionBar addSubview:replyButton];
    [replyButton release];
}

-(NSTextField *)embedTextFieldWithFrame:(NSRect)frame text:(NSString *)text font:(NSFont *)font color:(NSColor *)color {
    DLEmbedForwardingTextField *field = [[[DLEmbedForwardingTextField alloc] initWithFrame:frame] autorelease];
    [field setBordered:NO];
    [field setDrawsBackground:NO];
    [field setEditable:NO];
    [field setSelectable:YES];
    [field setFont:font];
    [field setTextColor:color];
    [field setStringValue:text ? text : @""];
    [[field cell] setLineBreakMode:NSLineBreakByTruncatingTail];
    return field;
}

-(NSString *)embedMediaURLFromDictionary:(NSDictionary *)media {
    id value = [media objectForKey:@"proxy_url"];
    if (!value || [value isKindOfClass:[NSNull class]]) {
        value = [media objectForKey:@"url"];
    }
    if (![value isKindOfClass:[NSString class]]) return nil;
    // Discord's media proxies may answer with WebP, which 10.6 cannot decode;
    // ask them for PNG (other hosts are left alone).
    NSString *host = [[NSURL URLWithString:value] host];
    if (([host hasPrefix:@"images-ext"] || [host isEqualToString:@"media.discordapp.net"]) &&
        [value rangeOfString:@"format="].location == NSNotFound) {
        value = [value stringByAppendingString:([value rangeOfString:@"?"].location == NSNotFound ? @"?format=png" : @"&format=png")];
    }
    return value;
}

-(void)startLoadingEmbedImageURL:(NSString *)imageURL {
    if (!imageURL || ![[HTTPCache sharedInstance] beginLoadingURL:imageURL]) {
        return;
    }
    AsyncHTTPGetRequest *request = [[AsyncHTTPGetRequest alloc] init];
    [request setDelegate:self];
    [request setUrl:imageURL];
    [request setCached:YES];
    [request start];
}

-(void)closeWebViewsInView:(NSView *)container {
    NSArray *subviews = [[container subviews] copy];
    NSEnumerator *enumerator = [subviews objectEnumerator];
    NSView *subview;
    while (subview = [enumerator nextObject]) {
        if ([subview isKindOfClass:[WebView class]]) {
            WebView *webView = (WebView *)subview;
            [webView setFrameLoadDelegate:nil];
            [webView setResourceLoadDelegate:nil];
            [webView setPolicyDelegate:nil];
            [webView setUIDelegate:nil];
            [[webView mainFrame] stopLoading];
            [webView close];
        } else {
            [self closeWebViewsInView:subview];
        }
    }
    [subviews release];
}

-(void)closeEmbedWebViews {
    NSEnumerator *enumerator = [embedViews objectEnumerator];
    NSView *embedView;
    while (embedView = [enumerator nextObject]) {
        [self closeWebViewsInView:embedView];
    }
}

-(void)rebuildStickerViews {
    NSEnumerator *oldViewEnumerator = [stickerViews objectEnumerator];
    NSView *oldView;
    while (oldView = [oldViewEnumerator nextObject]) {
        [oldView removeFromSuperview];
    }
    [stickerViews removeAllObjects];
    stickersHeight = 0.0;

    NSArray *items = [representedObject stickerItems];
    NSInteger count = MIN(3, (NSInteger)[items count]);
    if (count <= 0) {
        return;
    }

    CGFloat displayScale = [[DLPreferencesHandler sharedInstance] messageDisplayScale];
    CGFloat spacing = 6.0;
    CGFloat availableWidth = MAX(120.0, NSWidth([insetView bounds]) - 88.0);
    CGFloat stickerSide = MIN(160.0 * displayScale, floor((availableWidth - spacing * (count - 1)) / count));
    stickerSide = MAX(82.0, stickerSide);
    stickersHeight = stickerSide + 8.0;

    for (NSInteger index = 0; index < count; index++) {
        NSDictionary *sticker = [items objectAtIndex:index];
        NSString *name = [[sticker objectForKey:@"name"] isKindOfClass:[NSString class]] ? [sticker objectForKey:@"name"] : @"Sticker";
        NSInteger formatType = [[sticker objectForKey:@"format_type"] integerValue];
        NSView *container = [[NSView alloc] initWithFrame:NSMakeRect(74.0 + index * (stickerSide + spacing), 0.0, stickerSide, stickerSide)];
        NSString *stickerURL = DLStickerURL(sticker);
        if (stickerURL) {
            DLEmbedForwardingImageView *imageView = [[DLEmbedForwardingImageView alloc] initWithFrame:[container bounds]];
            [imageView setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
            [imageView setImageScaling:NSImageScaleProportionallyUpOrDown];
            [imageView setAnimates:(formatType == 2 || formatType == 4)];
            [imageView setToolTip:name];
            NSData *cachedData = [[HTTPCache sharedInstance] cachedDataForURL:stickerURL];
            if (cachedData) {
                [imageView setImage:[[[NSImage alloc] initWithData:cachedData] autorelease]];
            } else {
                [self startLoadingEmbedImageURL:stickerURL];
            }
            [container addSubview:imageView];
            [imageView release];
        } else {
            NSString *lowercaseName = [name lowercaseString];
            NSString *fallbackSymbol = @"✨";
            if ([lowercaseName rangeOfString:@"wave"].location != NSNotFound || [lowercaseName rangeOfString:@"hello"].location != NSNotFound) {
                fallbackSymbol = @"👋";
            } else if ([lowercaseName rangeOfString:@"happy"].location != NSNotFound || [lowercaseName rangeOfString:@"smile"].location != NSNotFound) {
                fallbackSymbol = @"😊";
            } else if ([lowercaseName rangeOfString:@"sad"].location != NSNotFound || [lowercaseName rangeOfString:@"cry"].location != NSNotFound) {
                fallbackSymbol = @"😢";
            } else if ([lowercaseName rangeOfString:@"laugh"].location != NSNotFound) {
                fallbackSymbol = @"😂";
            } else if ([lowercaseName rangeOfString:@"love"].location != NSNotFound || [lowercaseName rangeOfString:@"heart"].location != NSNotFound) {
                fallbackSymbol = @"❤️";
            }
            NSTextField *label = [self embedTextFieldWithFrame:[container bounds]
                text:fallbackSymbol
                font:[NSFont systemFontOfSize:64.0 * displayScale]
                color:[DLUtil nativePrimaryTextColor]];
            [label setAlignment:NSCenterTextAlignment];
            [label setToolTip:[NSString stringWithFormat:DLLocalizedString(@"%@ (Lottie sticker)"), name]];
            [container addSubview:label];
        }
        [insetView addSubview:container];
        [stickerViews addObject:container];
        [container release];
    }
}

-(void)rebuildEmbedViews {
    [self closeEmbedWebViews];
    NSEnumerator *oldViewEnumerator = [embedViews objectEnumerator];
    NSView *oldView;
    while (oldView = [oldViewEnumerator nextObject]) {
        [oldView removeFromSuperview];
    }
    [embedViews removeAllObjects];
    embedsHeight = 0.0;
    if (![[DLPreferencesHandler sharedInstance] showEmbeds]) return;

    CGFloat displayScale = [[DLPreferencesHandler sharedInstance] messageDisplayScale];
    CGFloat cardWidth = MIN(410.0 * displayScale, MAX(240.0, NSWidth([insetView bounds]) - 88.0));
    NSInteger embedCount = 0;
    NSEnumerator *enumerator = [[representedObject embeds] objectEnumerator];
    NSDictionary *embed;
    while ((embed = [enumerator nextObject]) && embedCount < 4) {
        NSString *title = [[embed objectForKey:@"title"] isKindOfClass:[NSString class]] ? [embed objectForKey:@"title"] : nil;
        NSString *description = [[embed objectForKey:@"description"] isKindOfClass:[NSString class]] ? [embed objectForKey:@"description"] : nil;
        NSString *embedURL = [[embed objectForKey:@"url"] isKindOfClass:[NSString class]] ? [embed objectForKey:@"url"] : nil;
        NSDictionary *provider = [[embed objectForKey:@"provider"] isKindOfClass:[NSDictionary class]] ? [embed objectForKey:@"provider"] : nil;
        NSDictionary *author = [[embed objectForKey:@"author"] isKindOfClass:[NSDictionary class]] ? [embed objectForKey:@"author"] : nil;
        NSString *providerName = [[provider objectForKey:@"name"] isKindOfClass:[NSString class]] ? [provider objectForKey:@"name"] : nil;
        NSString *authorName = [[author objectForKey:@"name"] isKindOfClass:[NSString class]] ? [author objectForKey:@"name"] : nil;
        NSDictionary *video = [[embed objectForKey:@"video"] isKindOfClass:[NSDictionary class]] ? [embed objectForKey:@"video"] : nil;
        NSDictionary *image = [[embed objectForKey:@"image"] isKindOfClass:[NSDictionary class]] ? [embed objectForKey:@"image"] : nil;
        NSDictionary *thumbnail = [[embed objectForKey:@"thumbnail"] isKindOfClass:[NSDictionary class]] ? [embed objectForKey:@"thumbnail"] : nil;
        NSDictionary *media = video ? video : (image ? image : thumbnail);
        NSString *mediaURL = [self embedMediaURLFromDictionary:media];
        BOOL hasVideo = video && [mediaURL length] > 0;

        CGFloat providerHeight = ([providerName length] || [authorName length]) ? 18.0 * displayScale : 0.0;
        CGFloat titleHeight = [title length] ? 20.0 * displayScale : 0.0;
        // Measure the description (CJK text wraps far sooner than a character
        // count suggests); at most six lines like the official card.
        CGFloat descriptionHeight = 0.0;
        if ([description length]) {
            NSDictionary *measure = [NSDictionary dictionaryWithObject:[NSFont systemFontOfSize:12.0 * displayScale] forKey:NSFontAttributeName];
            NSRect bounds = [description boundingRectWithSize:NSMakeSize(cardWidth - 30.0, 10000.0)
                                                      options:NSStringDrawingUsesLineFragmentOrigin attributes:measure];
            descriptionHeight = MIN(ceil(NSHeight(bounds)) + 4.0, 6.0 * 16.0 * displayScale);
        }
        CGFloat mediaHeight = 0.0;
        if ([mediaURL length]) {
            CGFloat mediaWidth = [[media objectForKey:@"width"] doubleValue];
            CGFloat originalHeight = [[media objectForKey:@"height"] doubleValue];
            if (mediaWidth > 0 && originalHeight > 0) {
                mediaHeight = (cardWidth - 26.0) * originalHeight / mediaWidth;
            } else {
                mediaHeight = hasVideo ? 205.0 * displayScale : 180.0 * displayScale;
            }
            mediaHeight = MIN(230.0 * displayScale, MAX(90.0 * displayScale, mediaHeight));
        }
        CGFloat cardHeight = 16.0 + providerHeight + titleHeight + descriptionHeight +
            (mediaHeight > 0 ? mediaHeight + 8.0 : 0.0);
        if (cardHeight <= 20.0) {
            continue;
        }

        // Official embed: dark rounded card with a coloured bar on the left
        // (the embed's colour, grey when it has none).
        NSBox *card = [[DLEmbedForwardingBox alloc] initWithFrame:NSMakeRect(74.0, 0.0, cardWidth, cardHeight)];
        [card setBoxType:NSBoxCustom];
        [card setBorderType:NSNoBorder];
        [card setCornerRadius:4.0];
        [card setFillColor:[DLUtil nativeSidebarColor]];
        [card setTitlePosition:NSNoTitle];
        [card setContentViewMargins:NSZeroSize];
        [card setFrame:NSMakeRect(74.0, 0.0, cardWidth, cardHeight)];
        NSView *cardContent = [card contentView];
        NSColor *accent = [DLUtil colorFromDiscordColorValue:[embed objectForKey:@"color"]];
        NSView_BGColor *accentBar = [[[NSView_BGColor alloc] initWithFrame:NSMakeRect(0.0, 0.0, 4.0, cardHeight)] autorelease];
        [accentBar setBackgroundColor:(accent ? accent : [DLUtil nativeBorderColor])];
        [accentBar setAutoresizingMask:NSViewHeightSizable];
        [cardContent addSubview:accentBar];
        CGFloat y = 8.0;
        if (mediaHeight > 0) {
            NSRect mediaFrame = NSMakeRect(14.0, y, cardWidth - 26.0, mediaHeight);
            if (hasVideo) {
                WebView *videoView = [[[WebView alloc] initWithFrame:mediaFrame] autorelease];
                NSString *escapedURL = [[mediaURL stringByReplacingOccurrencesOfString:@"&" withString:@"&amp;"] stringByReplacingOccurrencesOfString:@"\"" withString:@"&quot;"];
                BOOL directVideo = [[mediaURL lowercaseString] rangeOfString:@".mp4"].location != NSNotFound || [[mediaURL lowercaseString] rangeOfString:@".webm"].location != NSNotFound;
                NSString *mediaHTML = directVideo
                    ? [NSString stringWithFormat:@"<video src=\"%@\" controls preload='metadata' style='width:100%%;height:100%%'></video>", escapedURL]
                    : [NSString stringWithFormat:@"<iframe src=\"%@\" frameborder='0' allowfullscreen style='width:100%%;height:100%%'></iframe>", escapedURL];
                NSString *html = [NSString stringWithFormat:@"<html><body style='margin:0;background:#111;overflow:hidden'>%@</body></html>", mediaHTML];
                [[videoView mainFrame] loadHTMLString:html baseURL:nil];
                [cardContent addSubview:videoView];
            } else {
                DLEmbedForwardingImageView *imageView = [[[DLEmbedForwardingImageView alloc] initWithFrame:mediaFrame] autorelease];
                [imageView setImageScaling:NSImageScaleProportionallyUpOrDown];
                NSData *cachedData = [[HTTPCache sharedInstance] cachedDataForURL:mediaURL];
                if (cachedData) {
                    [imageView setImage:[[[NSImage alloc] initWithData:cachedData] autorelease]];
                } else {
                    [self startLoadingEmbedImageURL:mediaURL];
                }
                [cardContent addSubview:imageView];
            }
            y += mediaHeight + 8.0;
        }
        if (descriptionHeight > 0) {
            NSTextField *descriptionField = [self embedTextFieldWithFrame:NSMakeRect(14.0, y, cardWidth - 26.0, descriptionHeight)
                text:description font:[NSFont systemFontOfSize:12.0 * displayScale] color:[DLUtil nativePrimaryTextColor]];
            [[descriptionField cell] setLineBreakMode:NSLineBreakByWordWrapping];
            [cardContent addSubview:descriptionField];
            y += descriptionHeight;
        }
        if (titleHeight > 0) {
            NSTextField *titleField = [self embedTextFieldWithFrame:NSMakeRect(14.0, y, cardWidth - 26.0, titleHeight)
                text:title font:[NSFont boldSystemFontOfSize:13.0 * displayScale] color:[DLUtil nativeLinkColor]];
            if ([embedURL length]) {
                NSMutableAttributedString *linkedTitle = [[[NSMutableAttributedString alloc] initWithString:title] autorelease];
                [linkedTitle addAttribute:NSFontAttributeName value:[NSFont boldSystemFontOfSize:13.0 * displayScale] range:NSMakeRange(0, [linkedTitle length])];
                [linkedTitle addAttribute:NSLinkAttributeName value:embedURL range:NSMakeRange(0, [linkedTitle length])];
                [titleField setAttributedStringValue:linkedTitle];
                [titleField setAllowsEditingTextAttributes:YES];
            }
            [cardContent addSubview:titleField];
            y += titleHeight;
        }
        if (providerHeight > 0) {
            NSString *byline = [authorName length] ? authorName : providerName;
            if ([providerName length] && [authorName length]) {
                byline = [NSString stringWithFormat:@"%@ — %@", authorName, providerName];
            }
            [cardContent addSubview:[self embedTextFieldWithFrame:NSMakeRect(14.0, y, cardWidth - 26.0, providerHeight)
                text:byline font:[NSFont boldSystemFontOfSize:11.0 * displayScale] color:[DLUtil nativeSecondaryTextColor]]];
        }
        [insetView addSubview:card];
        [embedViews addObject:card];
        [card release];
        embedsHeight += cardHeight + 8.0;
        embedCount++;
    }
}

-(void)layoutDynamicMessageViews {
    CGFloat attachmentsHeight = 0;
    NSUInteger attachmentIndex = 0;
    NSEnumerator *enumerator = [[representedObject attachments] objectEnumerator];
    DLAttachment *attachment;
    while (attachment = [enumerator nextObject]) {
        if (attachmentIndex >= [attachmentViews count]) {
            break;
        }
        AttachmentPreviewViewController *attachmentVC = [attachmentViews objectAtIndex:attachmentIndex];
        NSRect frame = [[attachmentVC attachmentView] frame];
        frame.origin.y = ((([self messageContentHeight] - attachmentsHeight) - [self headerSpacing]) - chatTextView.frame.size.height) - frame.size.height;
        if ([representedObject referencedMessage]) {
            frame.origin.y -= referencedMessageView.frame.size.height;
        }
        frame.origin.x = chatTextView.frame.origin.x + chatTextView.textContainerInset.height;
        [[attachmentVC attachmentView] setFrame:frame];
        attachmentsHeight += [attachment scaledHeight] + ATTACHMENT_SPACING;
        attachmentIndex++;
    }

    BOOL hasReactions = [[[representedObject reactionSummary] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] length] > 0;
    CGFloat stickerY = hasReactions ? [self reactionViewHeight] : 0.0;
    NSEnumerator *stickerEnumerator = [stickerViews objectEnumerator];
    NSView *stickerView;
    while (stickerView = [stickerEnumerator nextObject]) {
        NSRect stickerFrame = [stickerView frame];
        stickerFrame.origin.y = stickerY + 4.0;
        [stickerView setFrame:stickerFrame];
    }

    CGFloat embedY = stickerY + stickersHeight;
    NSEnumerator *embedEnumerator = [embedViews reverseObjectEnumerator];
    NSView *embedView;
    while (embedView = [embedEnumerator nextObject]) {
        NSRect embedFrame = [embedView frame];
        embedFrame.origin.y = embedY + 4.0;
        [embedView setFrame:embedFrame];
        embedY += embedFrame.size.height + 8.0;
    }

    if ([representedObject referencedMessage]) {
        NSRect referencedFrame = referencedMessageView.frame;
        referencedFrame.origin.y = NSHeight([insetView bounds]) - referencedFrame.size.height;
        // Stay inside the message text column: the text view keeps a 16pt right
        // margin, and 8pt of the reply text field's internal margin is reserved
        // with it, so the truncation mark does not ride the window edge.
        referencedFrame.size.width = NSWidth([insetView bounds]) - 24;
        [referencedMessageView setFrame:referencedFrame];
    }
}

-(void)layoutForCurrentViewFrame {
    NSRect insetFrame = [insetView frame];
    insetFrame.origin.x = 0.0;
    insetFrame.origin.y = compactDisplay ? [self headerSpacing] : 6.0;
    insetFrame.size.width = NSWidth([view bounds]);
    CGFloat dividerHeight = [self dateDividerHeight];
    insetFrame.size.height = MAX(0.0, NSHeight([view bounds]) - insetFrame.origin.y - dividerHeight);
    [insetView setFrame:insetFrame];
    if (dateDividerView) {
        [dateDividerView setHidden:(dividerHeight <= 0.0)];
        [dateDividerView setFrame:NSMakeRect(0.0, NSHeight([view bounds]) - dividerHeight,
                                             NSWidth([view bounds]), dividerHeight)];
    }
    NSRect actionFrame = [messageActionBar frame];
    actionFrame.origin.x = MAX(4.0, NSWidth([insetView bounds]) - actionFrame.size.width - 8.0);
    actionFrame.origin.y = MAX(0.0, NSHeight([insetView bounds]) - actionFrame.size.height);
    [messageActionBar setFrame:actionFrame];
    [self layoutMessageHeaderFields];
    [self syncAvatarProfileButton];
    if (viewHasLoaded) {
        [self layoutDynamicMessageViews];
    }
}

-(void)loadCustomEmojiImages {
    NSString *customEmojiRegex = @"<a?:[A-Za-z0-9_]+:[0-9]+>";
    NSArray *matches = [[representedObject content] componentsMatchedByRegex:customEmojiRegex];
    NSMutableSet *requestedIDs = [NSMutableSet set];
    NSEnumerator *enumerator = [matches objectEnumerator];
    NSString *match;
    while (match = [enumerator nextObject]) {
        NSString *emojiID = [match stringByMatching:@":([0-9]+)>$" capture:1L];
        if (!emojiID || [requestedIDs containsObject:emojiID]) {
            continue;
        }
        [requestedIDs addObject:emojiID];
        BOOL animated = [match hasPrefix:@"<a:"];
        NSString *emojiURL = DLCustomEmojiURL(emojiID, animated);
        if (![[HTTPCache sharedInstance] beginLoadingURL:emojiURL]) {
            continue;
        }
        AsyncHTTPGetRequest *request = [[AsyncHTTPGetRequest alloc] init];
        [request setDelegate:self];
        [request setUrl:emojiURL];
        [request setCached:YES];
        [request start];
    }
    enumerator = [[representedObject reactions] objectEnumerator];
    NSDictionary *reaction;
    while (reaction = [enumerator nextObject]) {
        id emojiID = [[reaction objectForKey:@"emoji"] objectForKey:@"id"];
        if (!emojiID || [emojiID isKindOfClass:[NSNull class]] || [requestedIDs containsObject:emojiID]) {
            continue;
        }
        [requestedIDs addObject:emojiID];
        NSDictionary *emoji = [reaction objectForKey:@"emoji"];
        NSString *emojiURL = DLCustomEmojiURL(emojiID, [[emoji objectForKey:@"animated"] boolValue]);
        if (![[HTTPCache sharedInstance] beginLoadingURL:emojiURL]) {
            continue;
        }
        AsyncHTTPGetRequest *request = [[AsyncHTTPGetRequest alloc] init];
        [request setDelegate:self];
        [request setUrl:emojiURL];
        [request setCached:YES];
        [request start];
    }
}
-(DLMessage *)representedObject {
    return representedObject;
}
-(void)setDelegate:(id<ChatItemViewControllerDelegate>)inDelegate {
    delegate = inDelegate;
}
-(void)setRepresentedObject:(DLMessage *)obj {
    [representedObject release];
    [obj retain];
    representedObject = obj;
    [self updateViewFromRepresentedObject];
}

-(NSAttributedString *)displayAttributedContent {
    NSAttributedString *content = [DLTextParser attributedContentStringForMessage:representedObject];
    if (!content || ![representedObject editedTimestamp] || isEditing) {
        return content;
    }

    NSMutableAttributedString *displayContent = [[[NSMutableAttributedString alloc] initWithAttributedString:content] autorelease];
    CGFloat displayScale = [[DLPreferencesHandler sharedInstance] messageDisplayScale];
    NSDictionary *attributes = [NSDictionary dictionaryWithObjectsAndKeys:
                                [NSFont systemFontOfSize:MAX(8.0, round(9.0 * displayScale))], NSFontAttributeName,
                                [DLUtil nativeSecondaryTextColor], NSForegroundColorAttributeName, nil];
    NSString *marker = [displayContent length] > 0 ? DLLocalizedString(@" (edited)") : @"(edited)";
    [displayContent appendAttributedString:[[[NSAttributedString alloc] initWithString:marker attributes:attributes] autorelease]];
    return displayContent;
}

-(void)updateViewFromRepresentedObject {
    [representedObject setDelegate:self];
    [[representedObject author] setDelegate:self];
    
    NSAttributedString *as = [self displayAttributedContent];
    if (as) {
        [[chatTextView textStorage] setAttributedString:as];
    }
    [self updateJumboEmojiLayout];

    NSString *reactionSummary = [representedObject reactionSummary];
    [reactionTextField setAttributedStringValue:[self attributedReactionSummary]];
    [reactionTextField setHidden:([reactionSummary length] == 0 || ![[DLPreferencesHandler sharedInstance] showReactions])];
    [self rebuildReactionButtons];
    [self updateReactionMenu];
    [editedInfoLabel setHidden:YES];
    [self loadCustomEmojiImages];
    [self rebuildStickerViews];
    if ([embedViews count] == 0 && [[representedObject embeds] count] > 0) {
        [self rebuildEmbedViews];
    }

    if (viewHasLoaded) {
        [self layoutDynamicMessageViews];
        [self refreshAnimatedEmojiTimer];
        [self syncAvatarProfileButton];
        return;
    }

    [usernameTextField setTextColor:[self authorNameColor]];
    [DLTwemojiRenderer setText:[[representedObject author] globalName] forLabel:usernameTextField];
    [avatarImageView setImage:[DLUtil imageResize:[[[NSImage alloc] initWithData:[[representedObject author] avatarImageData]] autorelease] newSize:avatarImageView.frame.size cornerRadius:[ChatItemViewController AVATAR_RADIUS]]];
    [[representedObject author] loadAvatarData];
    
    NSString *displayTimestamp = [DLUtil discordTimestampStringForDate:[representedObject timestamp]];
    [timestampTextField setStringValue:displayTimestamp];
    [self layoutMessageHeaderFields];
    
    CGFloat attachmentsHeight = 0;
    NSMutableArray *views = [[NSMutableArray alloc] init];
    NSEnumerator *e = [[representedObject attachments] objectEnumerator];
    DLAttachment *attachment;
    while (attachment = [e nextObject]) {
        AttachmentPreviewViewController *attachmentVC = [[AttachmentPreviewViewController alloc] initWithNibNamed:@"AttachmentPreviewViewController" bundle:nil];
        [attachmentVC setRepresentedObject:attachment];
        NSRect frame = [attachmentVC attachmentView].frame;
        frame.origin.y = ((([self messageContentHeight] - attachmentsHeight) - [self headerSpacing]) - chatTextView.frame.size.height) - frame.size.height;
        if ([representedObject referencedMessage]) {
            frame.origin.y -= referencedMessageView.frame.size.height;
        }
        frame.origin.x = chatTextView.frame.origin.x + chatTextView.textContainerInset.height;
        [[attachmentVC attachmentView] setFrame:frame];
        [views addObject:attachmentVC];
        [insetView addSubview:attachmentVC.attachmentView];
        attachmentsHeight += [attachment scaledHeight] + ATTACHMENT_SPACING;
        [attachmentVC release];
    }
    attachmentViews = views;
    
    CGFloat shift = 0;
    if ([representedObject referencedMessage] && !viewHasLoaded) {
        [[[representedObject referencedMessage] author] setDelegate:self];
        shift = referencedMessageView.frame.size.height;
        
        NSMutableAttributedString *attStr = [[NSMutableAttributedString alloc] initWithString:[[[[representedObject referencedMessage] author] globalName] stringByAppendingString:@" "]];
        [attStr addAttribute:NSFontAttributeName value:[NSFont boldSystemFontOfSize:12 * [[DLPreferencesHandler sharedInstance] messageDisplayScale]] range:NSMakeRange(0, attStr.length)];
        [attStr appendAttributedString:[DLTextParser attributedContentStringForMessage:[representedObject referencedMessage]]];
        NSMutableParagraphStyle *style = [[NSMutableParagraphStyle alloc] init];
        style.lineBreakMode = NSLineBreakByTruncatingTail;
        [attStr addAttribute:NSParagraphStyleAttributeName value:style range:NSMakeRange(0, attStr.length)];
        [referencedMessageTextField setAttributedStringValue:attStr];
        
        [referencedMessageAvatarImageView setImage:[DLUtil imageResize:[[[NSImage alloc] initWithData:[[[representedObject referencedMessage] author] avatarImageData]] autorelease] newSize:referencedMessageAvatarImageView.frame.size cornerRadius:[ChatItemViewController REFERENCED_AVATAR_RADIUS]]];
        NSRect frame = usernameTextField.frame;
        frame.origin.y -= shift;
        [usernameTextField setFrame:frame];
        frame = timestampTextField.frame;
        frame.origin.y -= shift;
        [timestampTextField setFrame:frame];
        frame = avatarImageView.frame;
        frame.origin.y -= shift;
        [avatarImageView setFrame:frame];
        [self syncAvatarProfileButton];
        
        [insetView addSubview:referencedMessageView];
        
        [[[representedObject referencedMessage] author] loadAvatarData];
    }
    [self layoutDynamicMessageViews];
    
    BOOL mentionedMyUser = NO;
    e = [[representedObject mentionedUsers] objectEnumerator];
    DLUser *u;
    while (u = [e nextObject]) {
        if ([u isEqual:[[DLController sharedInstance] myUser]]) {
            mentionedMyUser = YES;
        }
    }
    
    if ([representedObject mentionedEveryone]) {
        mentionedMyUser = YES;
    }
    
    if (mentionedMyUser) {
        usesMentionBackground = YES;
        [insetView setBackgroundColor:[DLUtil nativeMentionColor]];
        [insetView setNeedsDisplay:YES];
    }
    
    [self syncAvatarProfileButton];
    viewHasLoaded = YES;
    [self refreshAnimatedEmojiTimer];
#if LEGACY_DISCORD_UI_DIAGNOSTICS
    [DLUIDiagnostics recordEvent:@"message-rendered" details:[NSDictionary dictionaryWithObjectsAndKeys:
                                      [NSNumber numberWithUnsignedInteger:[[representedObject content] length]], @"content_length",
                                      [NSNumber numberWithDouble:[self expectedHeight]], @"expected_height",
                                      [NSNumber numberWithDouble:NSHeight([self.view frame])], @"actual_height", nil]];
#endif
}

-(void)setSearchHighlighted:(BOOL)highlighted {
    searchHighlighted = highlighted;
    if (searchHighlighted) {
        [insetView setBackgroundColor:[DLUtil nativeTagColor]];
    } else if (usesMentionBackground) {
        [insetView setBackgroundColor:[DLUtil nativeMentionColor]];
    } else {
        [insetView setBackgroundColor:[NSColor clearColor]];
    }
    [insetView setNeedsDisplay:YES];
}

-(void)setCompactDisplay:(BOOL)compact {
    if ([representedObject referencedMessage]) {
        compact = NO;
    }
    compactDisplay = compact;
    NSRect insetFrame = [insetView frame];
    insetFrame.origin.y = compactDisplay ? [self headerSpacing] : 6.0;
    [insetView setFrame:insetFrame];
    [avatarImageView setHidden:compactDisplay];
    [avatarProfileButton setHidden:compactDisplay];
    [usernameTextField setHidden:compactDisplay];
    [timestampTextField setHidden:compactDisplay];
    if (viewHasLoaded) {
        [self layoutForCurrentViewFrame];
    } else {
        [self syncAvatarProfileButton];
    }
}

-(void)setDateDividerDate:(NSDate *)date {
    if (date == dateDividerDate || (date && dateDividerDate && [date isEqualToDate:dateDividerDate])) return;
    [dateDividerDate release];
    dateDividerDate = [date retain];
    if (date) {
        if (!dateDividerView) {
            dateDividerView = [[DLDateDividerView alloc] initWithFrame:NSZeroRect];
            [dateDividerView setAutoresizingMask:NSViewWidthSizable | NSViewMinYMargin];
            [view addSubview:dateDividerView];
        }
        NSDateFormatter *formatter = [[[NSDateFormatter alloc] init] autorelease];
        [formatter setDateStyle:NSDateFormatterLongStyle];
        [formatter setTimeStyle:NSDateFormatterNoStyle];
        // The divider follows the app language, not the Mac's system locale.
        [formatter setLocale:[DLLocalization localeForAppLanguage]];
        [(DLDateDividerView *)dateDividerView setTitle:[formatter stringFromDate:date]];
    }
    [self layoutForCurrentViewFrame];
}

-(void)setGroupedMessageFollows:(BOOL)follows {
    if (groupedMessageFollows == follows) {
        return;
    }
    CGFloat groupShift = round(12.0 * [[DLPreferencesHandler sharedInstance] messageDisplayScale]);
    CGFloat shift = follows ? -groupShift : groupShift;
    NSRect frame = [usernameTextField frame];
    frame.origin.y += shift;
    [usernameTextField setFrame:frame];
    frame = [timestampTextField frame];
    frame.origin.y += shift;
    [timestampTextField setFrame:frame];
    groupedMessageFollows = follows;
    if (viewHasLoaded) {
        [self layoutForCurrentViewFrame];
    }
}
#if LEGACY_DISCORD_UI_DIAGNOSTICS
-(BOOL)isCompactDisplay {
    return compactDisplay;
}
-(CGFloat)diagnosticAvailableMessageWidth {
    CGFloat inset = [chatTextView textContainerInset].width;
    return MAX(0.0, NSWidth([chatTextView bounds]) - (inset * 2.0));
}
-(CGFloat)diagnosticCalculatedTextHeight {
    NSRect usedRect = [[chatTextView layoutManager] usedRectForTextContainer:[chatTextView textContainer]];
    return NSHeight(usedRect) + ([chatTextView textContainerInset].height * 2.0);
}
-(CGFloat)diagnosticDisplayedTextHeight {
    return NSHeight([chatTextView frame]);
}
#endif

-(BOOL)isMessageActionBarVisible {
    return ![messageActionBar isHidden];
}

-(void)hideMessageActionBar {
    [messageActionBar setHidden:YES];
}

-(void)addReply {
    [delegate addReferencedMessage:representedObject];
}

-(void)setIsMyContent:(BOOL)mine {
    isMyContent = mine;
}

-(void)beginEditingContent {
    if ([delegate chatViewShouldBeginEditing:self]) {
        isEditing = YES;
        [chatTextView setString:[representedObject content]];
        [chatTextView setEditable:YES];
        [chatTextView setDrawsBackground:YES];
        [editDismissInfoLabel setHidden:NO];
    }
}
-(void)showAuthorProfile:(id)sender {
    if ([delegate respondsToSelector:@selector(chatView:showProfileForUser:relativeToView:)]) {
        [delegate chatView:self showProfileForUser:[representedObject author] relativeToView:avatarImageView];
    }
}
-(void)endEditingContent {
    isEditing = NO;
    [chatTextView setEditable:NO];
    [chatTextView setDrawsBackground:NO];
    [editDismissInfoLabel setHidden:YES];
}
-(BOOL)isBeingEdited {
    return isEditing;
}
-(void)beginDeletingMessage {
    [delegate chatViewMessageShouldBeDeleted:self];
}
-(void)becomeWindowFirstResponderForEditing:(NSWindow *)window {
    [window makeFirstResponder:chatTextView];
}
-(void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [self stopAnimatedEmojiPlayback];
    [insetView setDelegate:nil];
    [self closeEmbedWebViews];
    [attachmentViews release];
    [embedViews release];
    [stickerViews release];
    [reactionButtons release];
    [reactionTextField release];
    [messageActionBar release];
    [avatarProfileButton release];
    [reactionMenu release];
    [contextMenu release];
    [editItem release];
    [deleteItem release];
    [representedObject release];
    [dateDividerDate release];
    [dateDividerView release];
    [self.view release];
    [super dealloc];
}

#pragma mark Delegated Functions

-(void)user:(DLUser *)u avatarDidUpdateWithData:(NSData *)data {
    if ([u isEqual:[representedObject author]]) {
        [avatarImageView setImage:[DLUtil imageResize:[[[NSImage alloc] initWithData:data] autorelease] newSize:avatarImageView.frame.size cornerRadius:[ChatItemViewController AVATAR_RADIUS]]];
    }
    if ([representedObject referencedMessage]) {
        if ([u isEqual:[[representedObject referencedMessage] author]]) {
            [referencedMessageAvatarImageView setImage:[DLUtil imageResize:[[[NSImage alloc] initWithData:data] autorelease] newSize:referencedMessageAvatarImageView.frame.size cornerRadius:[ChatItemViewController REFERENCED_AVATAR_RADIUS]]];
        }
    }
#if LEGACY_DISCORD_UI_DIAGNOSTICS
    [DLUIDiagnostics recordEvent:@"message-avatar-updated" details:[NSDictionary dictionaryWithObjectsAndKeys:
                                      [NSNumber numberWithUnsignedInteger:[[representedObject content] length]], @"content_length",
                                      [NSNumber numberWithDouble:[self expectedHeight]], @"expected_height",
                                      [NSNumber numberWithDouble:NSHeight([self.view frame])], @"actual_height", nil]];
#endif
}

-(void)copyStringToPasteboard:(NSString *)string {
    if (![string length]) return;
    NSPasteboard *pasteboard = [NSPasteboard generalPasteboard];
    [pasteboard declareTypes:[NSArray arrayWithObject:NSStringPboardType] owner:nil];
    [pasteboard setString:string forType:NSStringPboardType];
}

-(void)copyMessageID:(id)sender {
    [self copyStringToPasteboard:[[representedObject messageID] description]];
}

-(void)copyAuthorID:(id)sender {
    [self copyStringToPasteboard:[[[representedObject author] userID] description]];
}

-(void)copyMessageText:(id)sender {
    [self copyStringToPasteboard:[representedObject content]];
}

-(void)copyMessageLink:(id)sender {
    DLController *controller = [DLController existingInstance];
    DLServer *server = [self authorServer];
    BOOL isDirect = !server || [server isEqual:[controller myServerItem]];
    NSString *guild = isDirect ? @"@me" : [[server serverID] description];
    NSString *channelID = [representedObject channelID] ? [[representedObject channelID] description]
                                                       : [[[controller selectedChannel] channelID] description];
    [self copyStringToPasteboard:[NSString stringWithFormat:@"https://discord.com/channels/%@/%@/%@",
                                  guild, channelID, [[representedObject messageID] description]]];
}

-(NSMenuItem *)contextItemWithTitle:(NSString *)title action:(SEL)action {
    NSMenuItem *item = [[[NSMenuItem alloc] initWithTitle:title action:action keyEquivalent:@""] autorelease];
    [item setTarget:self];
    return item;
}

-(DLChannel *)messageChannel {
    DLController *controller = [DLController existingInstance];
    DLChannel *channel = [representedObject channelID] ? [controller loadedChannelWithID:[[representedObject channelID] description]] : nil;
    return channel ? channel : [controller selectedChannel];
}

// Own permission in the message's channel (threads use their parent's
// overwrites). Always NO outside servers.
-(BOOL)hasChannelPermission:(unsigned long long)permission {
    DLChannel *channel = [self messageChannel];
    if (![channel isKindOfClass:[DLServerChannel class]]) return NO;
    DLServerChannel *serverChannel = (DLServerChannel *)channel;
    if ([serverChannel isThread] && [[serverChannel parentID] isKindOfClass:[NSString class]]) {
        DLChannel *parent = [[DLController existingInstance] loadedChannelWithID:[serverChannel parentID]];
        if ([parent isKindOfClass:[DLServerChannel class]]) serverChannel = (DLServerChannel *)parent;
    }
    DLServer *server = [[DLController existingInstance] loadedServerWithID:[serverChannel serverID]];
    return [server iHavePermission:permission withOverwrites:[serverChannel permissionOverwrites]];
}

-(NSMenuItem *)contextItemWithTitle:(NSString *)title action:(SEL)action icon:(NSString *)icon {
    NSMenuItem *item = [self contextItemWithTitle:title action:action];
    if (icon) [DLDarkMenu setIconName:icon forItem:item];
    return item;
}

// Rebuilt before every display, in the official client's order. Developer
// Mode (Settings > Advanced) adds Copy Message ID at the end.
-(void)rebuildContextMenu {
    [contextMenu removeAllItems];
    [contextMenu setAutoenablesItems:NO];
    DLChannel *channel = [self messageChannel];
    BOOL inServer = [channel isKindOfClass:[DLServerChannel class]];
    NSMenuItem *reactionRootItem = [[[NSMenuItem alloc] initWithTitle:DLLocalizedString(@"Add Reaction") action:NULL keyEquivalent:@""] autorelease];
    [reactionRootItem setSubmenu:reactionMenu];
    [contextMenu addItem:reactionRootItem];
    [contextMenu addItem:[NSMenuItem separatorItem]];
    // Forwarded messages cannot be edited, as in the official client.
    if (isMyContent && ![representedObject isForwarded]) {
        [DLDarkMenu setIconName:@"pencil" forItem:editItem];
        [contextMenu addItem:editItem];
    }
    [contextMenu addItem:[self contextItemWithTitle:DLLocalizedString(@"Reply") action:@selector(addReply) icon:@"reply"]];
    if (inServer && ![channel isThread] &&
        ([channel type] == ChannelTypeStandard || [channel type] == ChannelTypeAnnouncements) &&
        [self hasChannelPermission:DLPermissionCreatePublicThreads]) {
        [contextMenu addItem:[self contextItemWithTitle:DLLocalizedString(@"Create Thread") action:@selector(createThreadFromMessage:) icon:@"thread"]];
    }
    if ([[representedObject content] length]) {
        [contextMenu addItem:[self contextItemWithTitle:DLLocalizedString(@"Copy Text") action:@selector(copyMessageText:) icon:@"copy"]];
    }
    BOOL canPin = !inServer || [self hasChannelPermission:DLPermissionManageMessages] ||
                  [self hasChannelPermission:DLPermissionPinMessages];
    if (canPin) {
        [contextMenu addItem:[self contextItemWithTitle:([representedObject isPinned] ? DLLocalizedString(@"Unpin Message") : DLLocalizedString(@"Pin Message"))
                                                 action:@selector(togglePinned:) icon:@"pin"]];
    }
    [contextMenu addItem:[self contextItemWithTitle:DLLocalizedString(@"Copy Message Link") action:@selector(copyMessageLink:) icon:@"link"]];
    if (isMyContent || (inServer && [self hasChannelPermission:DLPermissionManageMessages])) {
        [contextMenu addItem:[NSMenuItem separatorItem]];
        [DLDarkMenu setStyle:DLDarkMenuItemStyleDanger forItem:deleteItem];
        [DLDarkMenu setIconName:@"trash" forItem:deleteItem];
        [contextMenu addItem:deleteItem];
    }
    if ([[DLPreferencesHandler sharedInstance] developerMode]) {
        [contextMenu addItem:[NSMenuItem separatorItem]];
        [contextMenu addItem:[self contextItemWithTitle:DLLocalizedString(@"Copy Message ID") action:@selector(copyMessageID:) icon:@"id"]];
    }
}

-(NSString *)channelLabelForMessage {
    DLChannel *channel = [self messageChannel];
    if ([channel isKindOfClass:[DLServerChannel class]] && [channel name]) return [@"#" stringByAppendingString:[channel name]];
    return DLLocalizedString(@"this conversation");
}

-(void)togglePinned:(id)sender {
    DLMessage *message = [[representedObject retain] autorelease];
    BOOL pin = ![message isPinned];
    DLDialog *dialog = [DLDialog dialogWithTitle:(pin ? DLLocalizedString(@"Pin It. Pin It Good.") : DLLocalizedString(@"Unpin Message"))
        message:(pin ? [NSString stringWithFormat:DLLocalizedString(@"Hey, just double checking that you want to pin this message to %@ for posterity and greatness?"), [self channelLabelForMessage]]
                     : DLLocalizedString(@"You sure you want to remove this pinned message?"))];
    [dialog addButtonWithTitle:(pin ? DLLocalizedString(@"Oh yeah. Pin it") : DLLocalizedString(@"Remove it please!"))
                         style:(pin ? DLDialogButtonStylePrimary : DLDialogButtonStyleDanger)];
    [dialog addButtonWithTitle:DLLocalizedString(@"Cancel") style:DLDialogButtonStyleLink];
    NSString *path = [NSString stringWithFormat:@"/channels/%@/pins/%@",
                      [[[self messageChannel] channelID] description], [[message messageID] description]];
    [dialog setHandler:^BOOL(DLDialog *shown, NSInteger buttonIndex) {
        if (buttonIndex != 0) return YES;
        [shown setBusy:YES];
        [shown retain];
        [[DLController sharedInstance] sendAPIRequestWithMethod:(pin ? @"PUT" : @"DELETE") path:path body:nil
            completion:^(id json, NSInteger status) {
                if (status >= 200 && status < 300) {
                    [message setPinned:pin];
                    [shown close];
                } else {
                    [shown setBusy:NO];
                    id error = [json isKindOfClass:[NSDictionary class]] ? [json objectForKey:@"message"] : nil;
                    [shown setErrorMessage:([error isKindOfClass:[NSString class]] ? error
                                            : [NSString stringWithFormat:DLLocalizedString(@"Something went wrong (HTTP %ld)."), (long)status])];
                }
                [shown release];
            }];
        return NO;
    }];
    [dialog showInWindow:[[self view] window]];
}

-(void)createThreadFromMessage:(id)sender {
    DLMessage *message = representedObject;
    NSString *suggested = [[[message content] componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]] objectAtIndex:0];
    if ([suggested length] > 40) suggested = [suggested substringToIndex:40];
    if (![suggested length]) suggested = DLLocalizedString(@"New Thread");
    CGFloat inner = 440.0 - 32.0;
    NSView *content = [[[NSView alloc] initWithFrame:NSMakeRect(0.0, 0.0, inner, 64.0)] autorelease];
    [content addSubview:[DLDialog sectionLabelWithString:DLLocalizedString(@"Thread Name") frame:NSMakeRect(0.0, 48.0, inner, 16.0)]];
    NSTextField *field = [DLDialog textFieldWithFrame:NSMakeRect(0.0, 0.0, inner, 40.0) placeholder:DLLocalizedString(@"New Thread")];
    [field setStringValue:suggested];
    [content addSubview:field];
    DLDialog *dialog = [DLDialog dialogWithTitle:DLLocalizedString(@"Create Thread") message:[NSString stringWithFormat:DLLocalizedString(@"in %@"), [self channelLabelForMessage]]];
    [dialog setContentView:content];
    [dialog addButtonWithTitle:DLLocalizedString(@"Create Thread") style:DLDialogButtonStylePrimary];
    [dialog addButtonWithTitle:DLLocalizedString(@"Cancel") style:DLDialogButtonStyleLink];
    NSString *path = [NSString stringWithFormat:@"/channels/%@/messages/%@/threads",
                      [[[self messageChannel] channelID] description], [[message messageID] description]];
    [dialog setHandler:^BOOL(DLDialog *shown, NSInteger buttonIndex) {
        if (buttonIndex != 0) return YES;
        NSString *name = [[field stringValue] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (![name length]) {
            [shown setErrorMessage:DLLocalizedString(@"Enter a thread name.")];
            return NO;
        }
        [shown setBusy:YES];
        [shown retain];
        [[DLController sharedInstance] sendAPIRequestWithMethod:@"POST" path:path
            body:[NSDictionary dictionaryWithObjectsAndKeys:name, @"name",
                  [NSNumber numberWithInteger:4320], @"auto_archive_duration", nil]
            completion:^(id json, NSInteger status) {
                if (status >= 200 && status < 300) {
                    [shown close];
                } else {
                    [shown setBusy:NO];
                    id error = [json isKindOfClass:[NSDictionary class]] ? [json objectForKey:@"message"] : nil;
                    [shown setErrorMessage:([error isKindOfClass:[NSString class]] ? error
                                            : [NSString stringWithFormat:DLLocalizedString(@"Something went wrong (HTTP %ld)."), (long)status])];
                }
                [shown release];
            }];
        return NO;
    }];
    [dialog showInWindow:[[self view] window]];
}

-(void)mouseWasDepressedWithEvent:(NSEvent *)event {
    if ((event.modifierFlags & NSControlKeyMask) == NSControlKeyMask) {
        [self rebuildContextMenu];
        [DLDarkMenu popUpContextMenu:contextMenu withEvent:event forView:insetView];
    }
}
-(void)mouseRightButtonWasDepressedWithEvent:(NSEvent *)event {
    [self rebuildContextMenu];
    [DLDarkMenu popUpContextMenu:contextMenu withEvent:event forView:insetView];
}
-(void)mouseEnteredView:(NSView *)hoveredView {
    if (hoveredView == insetView) {
        [[NSNotificationCenter defaultCenter] postNotificationName:DLMessageActionBarDidShowNotification object:self];
    }
}
-(void)mouseExitedView:(NSView *)hoveredView {
    if (hoveredView == insetView) {
        [[NSNotificationCenter defaultCenter] postNotificationName:DLMessageActionBarDidHideNotification object:self];
    }
}

-(NSMenu *)textViewContextMenu {
    [self rebuildContextMenu];
    return contextMenu;
}
-(void)escapeKeyWasPressed {
    [self endEditingContent];
    [[chatTextView textStorage] setAttributedString:[self displayAttributedContent]];
    [delegate chatView:self didEndEditingWithCommit:NO];
}
-(void)messageContentWasUpdated {
#if LEGACY_DISCORD_UI_DIAGNOSTICS
    [DLUIDiagnostics recordEvent:@"message-model-updated" details:[NSDictionary dictionaryWithObject:[NSNumber numberWithUnsignedInteger:[[representedObject content] length]] forKey:@"content_length"]];
#endif
    [self updateViewFromRepresentedObject];
    [delegate chatViewContentWasUpdated:self];
}
-(void)messageWasDeleted {
    [delegate chatViewMessageWasDeleted:self];
}

-(void)requestDidFinishLoading:(AsyncHTTPRequest *)request {
    if ([request result] != HTTPResultOK) {
        [[HTTPCache sharedInstance] endLoadingURL:[request url]];
    }
    [request release];
}

-(DLServer *)authorServer {
    DLController *controller = [DLController existingInstance];
    DLServer *server = [representedObject serverID] ? [controller loadedServerWithID:[representedObject serverID]] : nil;
    return server ? server : [controller selectedServer];
}

// Gateway messages carry the author's roles; REST history does not, so fall
// back to the server's member cache, which fills as member data arrives.
-(NSColor *)authorNameColor {
    DLServer *server = [self authorServer];
    NSArray *roles = [representedObject memberRoles];
    if (!roles) roles = [[server memberWithUserID:[[representedObject author] userID]] roles];
    NSColor *roleColor = [DLUtil roleColorForRoleIDs:roles inServer:server];
    return roleColor ? roleColor : [DLUtil nativePrimaryTextColor];
}

// Theme or gradient size changed: plain message backgrounds follow at once
// (text colors follow when the channel is rendered again).
-(void)themeBackgroundsDidChange:(NSNotification *)notification {
    if (!viewHasLoaded) return;
    NSColor *background = [DLUtil nativeContentColor];
    [(NSView_BGColor *)self.view setBackgroundColor:background];
    [chatTextView setBackgroundColor:background];
    NSEnumerator *buttonEnumerator = [reactionButtons objectEnumerator];
    NSButton *button;
    while ((button = [buttonEnumerator nextObject])) [button setNeedsDisplay:YES];
    [self.view setNeedsDisplay:YES];
}

-(void)serverMembersDidUpdate:(NSNotification *)notification {
    if (!viewHasLoaded || !usernameTextField || [representedObject memberRoles]) return;
    if ([notification object] != [self authorServer]) return;
    NSColor *color = [self authorNameColor];
    if ([color isEqual:[usernameTextField textColor]]) return;
    [usernameTextField setTextColor:color];
    [DLTwemojiRenderer setText:[[representedObject author] globalName] forLabel:usernameTextField];
    [self layoutMessageHeaderFields];
}

-(void)cachedEmojiDidUpdate:(NSNotification *)notification {
    NSString *updatedURL = [notification object];
    NSEnumerator *stickerEnumerator = [[representedObject stickerItems] objectEnumerator];
    NSDictionary *sticker;
    while (sticker = [stickerEnumerator nextObject]) {
        if ([DLStickerURL(sticker) isEqualToString:updatedURL]) {
            [self rebuildStickerViews];
            [self layoutDynamicMessageViews];
            [delegate chatViewContentWasUpdated:self];
            return;
        }
    }

    BOOL messageUsesEmoji = NO;
    NSEnumerator *reactionEnumerator = [[representedObject reactions] objectEnumerator];
    NSDictionary *reaction;
    while (reaction = [reactionEnumerator nextObject]) {
        NSDictionary *emoji = [reaction objectForKey:@"emoji"];
        id emojiID = [emoji objectForKey:@"id"];
        if (emojiID && ![emojiID isKindOfClass:[NSNull class]] &&
            [DLCustomEmojiURL(emojiID, [[emoji objectForKey:@"animated"] boolValue]) isEqualToString:updatedURL]) {
            messageUsesEmoji = YES;
            break;
        }
    }
    if (!messageUsesEmoji) {
        NSString *content = [representedObject content];
        NSArray *matches = [content componentsMatchedByRegex:@"<a?:[A-Za-z0-9_]+:[0-9]+>"];
        NSEnumerator *matchEnumerator = [matches objectEnumerator];
        NSString *match;
        while (match = [matchEnumerator nextObject]) {
            NSString *emojiID = [match stringByMatching:@":([0-9]+)>$" capture:1L];
            if ([DLCustomEmojiURL(emojiID, [match hasPrefix:@"<a:"]) isEqualToString:updatedURL]) {
                messageUsesEmoji = YES;
                break;
            }
        }
    }
    BOOL embedUsesImage = NO;
    NSEnumerator *embedEnumerator = [[representedObject embeds] objectEnumerator];
    NSDictionary *embed;
    while (embed = [embedEnumerator nextObject]) {
        NSArray *mediaKeys = [NSArray arrayWithObjects:@"image", @"thumbnail", nil];
        NSEnumerator *keyEnumerator = [mediaKeys objectEnumerator];
        NSString *mediaKey;
        while (mediaKey = [keyEnumerator nextObject]) {
            NSDictionary *media = [[embed objectForKey:mediaKey] isKindOfClass:[NSDictionary class]] ? [embed objectForKey:mediaKey] : nil;
            if ([[self embedMediaURLFromDictionary:media] isEqualToString:updatedURL]) {
                embedUsesImage = YES;
                break;
            }
        }
        if (embedUsesImage) {
            break;
        }
    }
    if (embedUsesImage) {
        [self rebuildEmbedViews];
        [self layoutDynamicMessageViews];
        [delegate chatViewContentWasUpdated:self];
        return;
    }
    if (!messageUsesEmoji) {
        return;
    }
    [[chatTextView textStorage] setAttributedString:[self displayAttributedContent]];
    [reactionTextField setAttributedStringValue:[self attributedReactionSummary]];
    [self rebuildReactionButtons];
    [self updateReactionMenu];
    [self rebuildMessageActionBar];
    [self updateJumboEmojiLayout];
    [self refreshAnimatedEmojiTimer];
    [delegate chatViewContentWasUpdated:self];
}

#pragma mark TextView Delegated Functions

-(void)textDidChange:(NSNotification *)notification {
    [delegate chatViewUpdatedWithEnteredText:self];
}

- (BOOL)textView:(NSTextView *)textView clickedOnLink:(id)link atIndex:(NSUInteger)charIndex {
    NSString *linkString = [link isKindOfClass:[NSURL class]] ? [(NSURL *)link absoluteString] : link;
    if ([linkString isKindOfClass:[NSString class]] && [linkString hasPrefix:[DLSpoilerLinkScheme stringByAppendingString:@":"]]) {
        NSRange spoilerRange;
        NSTextStorage *storage = [textView textStorage];
        if (charIndex < [storage length] &&
            [storage attribute:NSLinkAttributeName atIndex:charIndex longestEffectiveRange:&spoilerRange inRange:NSMakeRange(0, [storage length])]) {
            [storage beginEditing];
            [storage removeAttribute:NSLinkAttributeName range:spoilerRange];
            [storage removeAttribute:NSToolTipAttributeName range:spoilerRange];
            [storage addAttribute:NSForegroundColorAttributeName value:[DLUtil nativePrimaryTextColor] range:spoilerRange];
            [storage addAttribute:NSBackgroundColorAttributeName value:[DLUtil nativeSelectionColor] range:spoilerRange];
            [storage endEditing];
        }
        return YES;
    }
    NSURL *url = [link isKindOfClass:[NSURL class]] ? link :
        ([link isKindOfClass:[NSString class]] ? [NSURL URLWithString:link] : nil);
    NSString *scheme = [[url scheme] lowercaseString];
    if (!url || !([scheme isEqualToString:@"https"] || [scheme isEqualToString:@"http"])) {
        return YES;
    }
    NSAlert *alert = [[[NSAlert alloc] init] autorelease];
    [alert setMessageText:DLLocalizedString(@"Open external link?")];
    [alert setInformativeText:[url absoluteString]];
    [alert addButtonWithTitle:DLLocalizedString(@"Open Link")];
    [alert addButtonWithTitle:DLLocalizedString(@"Cancel")];
    if ([alert runModal] == NSAlertFirstButtonReturn) {
        [[NSWorkspace sharedWorkspace] openURL:url];
    }
    return YES;
}

- (BOOL)textView:(NSTextView *)aTextView doCommandBySelector:(SEL)aSelector
{
    if (aSelector == @selector(insertNewline:)) {
        NSEvent * event = [NSApp currentEvent];
        if ((event.modifierFlags & NSShiftKeyMask) != NSShiftKeyMask) {
            [self endEditingContent];
            [representedObject setContent:[chatTextView string]];
            [delegate chatView:self didEndEditingWithCommit:YES];
            return YES;
        }
    }
    return NO;
}

@end
