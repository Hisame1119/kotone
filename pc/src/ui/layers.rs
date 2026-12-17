//! The one place that decides how the app's floating layers stack (z-order).
//!
//! Ranks, back to front:
//! 1. Page content and carousels (`Order::Background`, egui's default layer).
//! 2. Compact bottom navigation, the Compact mini bar and the floating player
//!    bar (`Order::Middle`, low): now playing covers them and their input is
//!    switched off while it is up, so a sheet's scrim never lets a click
//!    through to them.
//! 3. Now playing (with the hero cover as its sublayer), the floating queue
//!    drawer and the settings sheet (`Order::Middle`, middle).
//! 4. The mobile bottom sheet and its scrim (`Order::Middle`, high), and the
//!    `...` controls: in the notch they live on `notch-items`
//!    (`Order::Foreground`); in the classic title bar they are drawn inside
//!    now playing after the carousel / morph artwork, so paint order within
//!    the layer keeps them in front of the artwork in every stage.
//! 5. The window buttons and the account button in their notch
//!    (`Order::Foreground`), so window controls stay reachable over sheets.
//! 6. Tooltips and the autoscroll marker (`Order::Tooltip`, display only).
//!
//! Exceptions, stated plainly:
//! - On Desktop the player bar's strip sits outside now playing's content
//!   and scrim region, so `player-bar` stays a sublayer just above now
//!   playing (see `apply`) and the bar remains usable there. The Compact
//!   mini bar and navigation have no such strip: they are rank 2.
//! - Ranks 1 and 6 are not managed here. Page content stays on egui's
//!   default `Order::Background` layer and tooltips / the autoscroll marker
//!   on `Order::Tooltip`; `apply` neither inserts nor re-orders them, so
//!   their place rests on egui's `Order` ordering alone (display only for
//!   rank 6, which never takes input).
//! - The rank-4 bottom sheet's scrim (and the rank-3 settings sheet's)
//!   does not cover the top 56pt titlebar band: the scrim starts below it
//!   so the window buttons stay undimmed and reachable. Backdrop input is
//!   therefore blocked below that band, not over the whole window.
//!
//! `apply` re-asserts this order every frame, so a layer that egui brought to
//! the front because it was clicked cannot drift out of its rank. That
//! rests on two premises, both load-bearing: egui's memory is not persisted
//! by this app (`persist_egui_memory` is false), so no layer order is
//! restored from a previous session, and the first `apply` of a session
//! runs before anything floating is drawn, inserting the ranked layers
//! into egui's order list in rank sequence. `move_to_top` only marks a
//! layer as wanting the top of its `Order`; it does not reorder layers
//! that are already in the list, so a scrambled pre-existing order would
//! not be repaired by `apply` alone.

use egui::{Id, LayerId, Order};

fn layer(order: Order, name: &'static str) -> LayerId {
    LayerId::new(order, Id::unique(name))
}

/// Rank 2: the Compact bottom navigation pill.
pub(super) fn compact_bottom_nav() -> LayerId {
    layer(Order::Middle, "compact-bottom-nav")
}

/// Rank 2: the Compact mini player bar.
pub(super) fn compact_mini_bar() -> LayerId {
    layer(Order::Middle, "compact-mini-bar")
}

/// Rank 2: the floating player bar over the page.
pub(super) fn floating_bar() -> LayerId {
    layer(Order::Middle, "floating-bar-area")
}

/// Desktop player bar strip over now playing (the exception above).
pub(super) fn player_bar() -> LayerId {
    layer(Order::Middle, "player-bar")
}

/// Rank 3: the now-playing overlay, queue sheet included.
pub(super) fn now_playing() -> LayerId {
    layer(Order::Middle, "now-playing")
}

/// Rank 3, just over now playing: the hero cover flying to and from the bar.
pub(super) fn hero_cover() -> LayerId {
    layer(Order::Middle, "np-hero-cover")
}

/// Rank 3: the queue drawer floating over a narrow page. The player bar's
/// seek strip goes above it (a sublayer of this layer, set where it is drawn).
pub(super) fn queue_float() -> LayerId {
    layer(Order::Middle, "queue-float")
}

/// Rank 3, over the floating queue: the settings sheet and its scrim.
pub(super) fn settings_sheet() -> LayerId {
    layer(Order::Middle, "settings-sheet")
}

/// Rank 4: the mobile bottom sheet and its scrim, over now playing.
pub(super) fn mobile_bottom_sheet() -> LayerId {
    layer(Order::Middle, "mobile-bottom-sheet")
}

/// Rank 4 on Desktop: the hover mini bar inside now playing.
pub(super) fn np_overlay_mini_bar() -> LayerId {
    layer(Order::Foreground, "np-overlay-mini-bar")
}

/// Rank 5: the window buttons (classic corner or notch body).
pub(super) fn window_buttons() -> LayerId {
    layer(Order::Foreground, "window-buttons")
}

/// Rank 4-5: what pages put in the notch (`...`, votes, the account button),
/// painted over the notch body but clear of the window buttons themselves.
pub(super) fn notch_items() -> LayerId {
    layer(Order::Foreground, "notch-items")
}

/// Every ranked layer, back to front, for the tests below.
#[cfg(test)]
fn table() -> [(u8, LayerId); 11] {
    [
        (2, compact_bottom_nav()),
        (2, compact_mini_bar()),
        (2, floating_bar()),
        (3, now_playing()),
        (3, hero_cover()),
        (3, queue_float()),
        (3, settings_sheet()),
        (4, mobile_bottom_sheet()),
        (4, np_overlay_mini_bar()),
        (5, window_buttons()),
        (5, notch_items()),
    ]
}

/// Re-assert the stacking order for this frame. Called once per frame before
/// anything floating is drawn; layers that are not up simply stay empty.
///
/// The sequence below is also the first-frame insertion order into egui's
/// layer list (see the module docs for why that premise matters): keep it
/// in rank sequence, back to front.
pub(super) fn apply(ctx: &egui::Context) {
    // Within `Order::Middle`, back to front. Marking every ranked layer as
    // wanting the top, in this sequence, keeps their relative order
    // whatever was clicked.
    for layer in [
        compact_bottom_nav(),
        compact_mini_bar(),
        floating_bar(),
        now_playing(),
        queue_float(),
        settings_sheet(),
        mobile_bottom_sheet(),
    ] {
        ctx.move_to_top(layer);
    }
    // Sublayers ride just above their parent: the hero cover over now
    // playing, and the Desktop player bar strip over now playing's backdrop
    // (its content and scrim stop above the strip).
    ctx.set_sublayer(now_playing(), hero_cover());
    ctx.set_sublayer(now_playing(), player_bar());
    // `Order::Foreground`: the hover mini bar under the window buttons, and
    // notch items over the notch body.
    ctx.move_to_top(np_overlay_mini_bar());
    ctx.move_to_top(window_buttons());
    ctx.set_sublayer(window_buttons(), notch_items());
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn layer_table_ranks_and_orders_never_go_backwards() {
        let table = table();
        for pair in table.windows(2) {
            assert!(pair[0].0 <= pair[1].0, "rank goes backwards: {pair:?}");
            assert!(pair[0].1.order <= pair[1].1.order, "order goes backwards: {pair:?}");
        }
        // No two ranked layers share an id, so none can silently alias another.
        for (i, (_, a)) in table.iter().enumerate() {
            for (_, b) in &table[i + 1..] {
                assert_ne!(a.id, b.id);
            }
        }
    }

    #[test]
    fn sheets_cover_now_playing_and_window_buttons_cover_sheets() {
        let rank = |want: LayerId| table().into_iter().find(|(_, l)| *l == want).map(|(r, _)| r).unwrap();
        // Compact chrome is covered by now playing (rank 2 under rank 3).
        assert!(rank(compact_mini_bar()) < rank(now_playing()));
        assert!(rank(compact_bottom_nav()) < rank(now_playing()));
        // The bottom sheet and its scrim cover the queue sheet (rank 4 over 3).
        assert!(rank(now_playing()) < rank(mobile_bottom_sheet()));
        assert!(rank(queue_float()) < rank(mobile_bottom_sheet()));
        // Window controls stay reachable over every sheet.
        assert!(rank(mobile_bottom_sheet()) < rank(window_buttons()));
        assert_eq!(window_buttons().order, Order::Foreground);
        assert_eq!(mobile_bottom_sheet().order, Order::Middle);
    }

    #[test]
    fn apply_inserts_ranked_layers_in_rank_order_on_a_fresh_context() {
        // The premise the stacking rests on, exercised for real: egui
        // memory is not persisted by this app, so a session starts from a
        // fresh context, and the first `apply` inserts the ranked layers
        // in rank sequence before anything floating is drawn. A later
        // click bringing a low layer to the front must not move it out of
        // its rank once `apply` runs again.
        let ctx = egui::Context::default();
        let ranked = [
            compact_bottom_nav(),
            compact_mini_bar(),
            floating_bar(),
            now_playing(),
            hero_cover(),
            player_bar(),
            queue_float(),
            settings_sheet(),
            mobile_bottom_sheet(),
            np_overlay_mini_bar(),
            window_buttons(),
            notch_items(),
        ];
        let actual = |ctx: &egui::Context| -> Vec<LayerId> {
            ctx.memory(|m| m.layer_ids().filter(|l| ranked.contains(l)).collect())
        };
        let mut out = ctx.run_ui(egui::RawInput::default(), |ui| apply(ui.ctx()));
        out.textures_delta.clear();
        assert_eq!(actual(&ctx), ranked, "first apply must insert in rank order");
        // Simulate egui bringing a clicked rank-2 layer to the front, then
        // the next frame's `apply`: the order must be the rank order again.
        let mut out = ctx.run_ui(egui::RawInput::default(), |ui| {
            ui.ctx().move_to_top(compact_mini_bar());
            apply(ui.ctx());
        });
        out.textures_delta.clear();
        assert_eq!(actual(&ctx), ranked, "a clicked layer drifted out of its rank");
    }
}
