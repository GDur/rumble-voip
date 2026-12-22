//! Which audio devices to offer, and what to call them.

use cpal::{DeviceDirection, DeviceType, InterfaceType};

/// False only if the device says it works the other way round. cpal's Android
/// backend counts every speaker as an input too (and every mic as an output).
pub fn faces(direction: DeviceDirection, is_input: bool) -> bool {
    match direction {
        DeviceDirection::Input => is_input,
        DeviceDirection::Output => !is_input,
        _ => true,
    }
}

/// Android names built-in devices after the phone model and also lists internal
/// routes (phone calls, loopback, tuners). Returns the name to show, or `None`
/// for a route that is of no use to the user.
pub fn android_label(
    name: &str,
    kind: DeviceType,
    interface: InterfaceType,
    address: Option<&str>,
) -> Option<String> {
    match interface {
        // A headset has a second, call-quality entry with the same name.
        InterfaceType::Bluetooth if kind == DeviceType::Headset => {
            return Some(format!("Bluetooth headset: {name}"))
        }
        InterfaceType::Bluetooth => return Some(format!("Bluetooth: {name}")),
        InterfaceType::Usb => return Some(format!("USB: {name}")),
        InterfaceType::Hdmi => return Some(format!("HDMI: {name}")),
        InterfaceType::Line => return Some(format!("Line: {name}")),
        _ => {}
    }
    let label = match kind {
        // Phones have several microphones, told apart by where they are.
        DeviceType::Microphone => match address.filter(|a| !a.is_empty()) {
            Some(place) => format!("Phone microphone ({place})"),
            None => "Phone microphone".to_string(),
        },
        DeviceType::Speaker => "Speaker".to_string(),
        DeviceType::Earpiece => "Earpiece".to_string(),
        DeviceType::Headset => "Wired headset".to_string(),
        DeviceType::Headphones => "Wired headphones".to_string(),
        DeviceType::HearingAid => format!("Hearing aid: {name}"),
        DeviceType::Dock => "Dock".to_string(),
        _ => return None,
    };
    Some(label)
}

/// What one direction's stream was opened for.
#[derive(Debug, Clone, Default)]
pub struct Opened {
    /// The device the user picked, `None` for the default one.
    pub chosen: Option<String>,
    /// The system's default device at that time.
    pub default: Option<String>,
    /// The picked device was not there, so the default one is in use.
    pub missing: bool,
}

/// Whether the stream has to be opened again: the user picked another device,
/// the system switched its default, or the picked device is back.
pub fn outdated(
    opened: &Opened,
    chosen: Option<&str>,
    default: Option<&str>,
    is_present: impl FnOnce(&str) -> bool,
) -> bool {
    opened.chosen.as_deref() != chosen
        || opened.default.as_deref() != default
        // Only asked while it was missing: listing devices is not free, and
        // a device in use may not show up in the list.
        || (opened.missing && chosen.is_some_and(is_present))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn opened(chosen: Option<&str>, default: &str, missing: bool) -> Opened {
        Opened {
            chosen: chosen.map(str::to_string),
            default: Some(default.to_string()),
            missing,
        }
    }

    #[test]
    fn nothing_changed_keeps_the_stream() {
        let same = opened(None, "laptop", false);
        assert!(!outdated(&same, None, Some("laptop"), |_| true));
        // A picked device that is open is not looked up again.
        let picked = opened(Some("box"), "laptop", false);
        assert!(!outdated(&picked, Some("box"), Some("laptop"), |_| {
            panic!("must not list the devices")
        }));
    }

    #[test]
    fn another_choice_or_default_reopens() {
        let same = opened(None, "laptop", false);
        assert!(outdated(&same, Some("box"), Some("laptop"), |_| true));
        assert!(outdated(&same, None, Some("box"), |_| true));
        assert!(outdated(&same, None, None, |_| true));
        let picked = opened(Some("box"), "laptop", false);
        assert!(outdated(&picked, None, Some("laptop"), |_| true));
    }

    #[test]
    fn a_missing_device_is_taken_when_it_returns() {
        let fallback = opened(Some("box"), "laptop", true);
        assert!(!outdated(&fallback, Some("box"), Some("laptop"), |_| false));
        assert!(outdated(&fallback, Some("box"), Some("laptop"), |_| true));
    }

    fn label(kind: DeviceType, interface: InterfaceType, address: &str) -> Option<String> {
        android_label("SM-S921B", kind, interface, Some(address))
    }

    #[test]
    fn speakers_are_not_inputs_and_unknown_devices_stay() {
        assert!(!faces(DeviceDirection::Output, true));
        assert!(!faces(DeviceDirection::Input, false));
        assert!(faces(DeviceDirection::Input, true));
        assert!(faces(DeviceDirection::Duplex, true));
        assert!(faces(DeviceDirection::Unknown, true));
    }

    #[test]
    fn built_in_devices_are_named_by_kind_not_phone_model() {
        use DeviceType::*;
        let built_in = InterfaceType::BuiltIn;
        assert_eq!(
            label(Microphone, built_in, "bottom").as_deref(),
            Some("Phone microphone (bottom)")
        );
        assert_eq!(
            label(Microphone, built_in, "").as_deref(),
            Some("Phone microphone")
        );
        assert_eq!(label(Speaker, built_in, "").as_deref(), Some("Speaker"));
    }

    #[test]
    fn external_devices_keep_their_name() {
        assert_eq!(
            android_label("Buds", DeviceType::Headset, InterfaceType::Bluetooth, None).as_deref(),
            Some("Bluetooth headset: Buds")
        );
        assert_eq!(
            android_label("Yeti", DeviceType::Unknown, InterfaceType::Usb, None).as_deref(),
            Some("USB: Yeti")
        );
    }

    #[test]
    fn internal_routes_are_hidden() {
        // Phone calls arrive as an unknown type, the loopback as virtual.
        assert_eq!(label(DeviceType::Unknown, InterfaceType::Unknown, ""), None);
        assert_eq!(
            label(DeviceType::Virtual, InterfaceType::Virtual, "0"),
            None
        );
        assert_eq!(label(DeviceType::Tuner, InterfaceType::Unknown, ""), None);
    }
}
