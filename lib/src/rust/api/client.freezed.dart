// GENERATED CODE - DO NOT MODIFY BY HAND
// coverage:ignore-file
// ignore_for_file: type=lint
// ignore_for_file: unused_element, deprecated_member_use, deprecated_member_use_from_same_package, use_function_type_syntax_for_parameters, unnecessary_const, avoid_init_to_null, invalid_override_different_default_values_named, prefer_expression_function_bodies, annotate_overrides, invalid_annotation_target, unnecessary_question_mark

part of 'client.dart';

// **************************************************************************
// FreezedGenerator
// **************************************************************************

// dart format off
T _$identity<T>(T value) => value;
/// @nodoc
mixin _$AudioEvent {





@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is AudioEvent);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'AudioEvent()';
}


}

/// @nodoc
class $AudioEventCopyWith<$Res>  {
$AudioEventCopyWith(AudioEvent _, $Res Function(AudioEvent) __);
}


/// Adds pattern-matching-related methods to [AudioEvent].
extension AudioEventPatterns on AudioEvent {
/// A variant of `map` that fallback to returning `orElse`.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case _:
///     return orElse();
/// }
/// ```

@optionalTypeArgs TResult maybeMap<TResult extends Object?>({TResult Function( AudioEvent_AudioVolume value)?  audioVolume,TResult Function( AudioEvent_UserTalking value)?  userTalking,TResult Function( AudioEvent_Disconnected value)?  disconnected,TResult Function( AudioEvent_VoiceProblem value)?  voiceProblem,TResult Function( AudioEvent_EchoLevels value)?  echoLevels,TResult Function( AudioEvent_Transmitting value)?  transmitting,TResult Function( AudioEvent_TunnelVoice value)?  tunnelVoice,TResult Function( AudioEvent_CryptResync value)?  cryptResync,TResult Function( AudioEvent_VoiceRoute value)?  voiceRoute,required TResult orElse(),}){
final _that = this;
switch (_that) {
case AudioEvent_AudioVolume() when audioVolume != null:
return audioVolume(_that);case AudioEvent_UserTalking() when userTalking != null:
return userTalking(_that);case AudioEvent_Disconnected() when disconnected != null:
return disconnected(_that);case AudioEvent_VoiceProblem() when voiceProblem != null:
return voiceProblem(_that);case AudioEvent_EchoLevels() when echoLevels != null:
return echoLevels(_that);case AudioEvent_Transmitting() when transmitting != null:
return transmitting(_that);case AudioEvent_TunnelVoice() when tunnelVoice != null:
return tunnelVoice(_that);case AudioEvent_CryptResync() when cryptResync != null:
return cryptResync(_that);case AudioEvent_VoiceRoute() when voiceRoute != null:
return voiceRoute(_that);case _:
  return orElse();

}
}
/// A `switch`-like method, using callbacks.
///
/// Callbacks receives the raw object, upcasted.
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case final Subclass2 value:
///     return ...;
/// }
/// ```

@optionalTypeArgs TResult map<TResult extends Object?>({required TResult Function( AudioEvent_AudioVolume value)  audioVolume,required TResult Function( AudioEvent_UserTalking value)  userTalking,required TResult Function( AudioEvent_Disconnected value)  disconnected,required TResult Function( AudioEvent_VoiceProblem value)  voiceProblem,required TResult Function( AudioEvent_EchoLevels value)  echoLevels,required TResult Function( AudioEvent_Transmitting value)  transmitting,required TResult Function( AudioEvent_TunnelVoice value)  tunnelVoice,required TResult Function( AudioEvent_CryptResync value)  cryptResync,required TResult Function( AudioEvent_VoiceRoute value)  voiceRoute,}){
final _that = this;
switch (_that) {
case AudioEvent_AudioVolume():
return audioVolume(_that);case AudioEvent_UserTalking():
return userTalking(_that);case AudioEvent_Disconnected():
return disconnected(_that);case AudioEvent_VoiceProblem():
return voiceProblem(_that);case AudioEvent_EchoLevels():
return echoLevels(_that);case AudioEvent_Transmitting():
return transmitting(_that);case AudioEvent_TunnelVoice():
return tunnelVoice(_that);case AudioEvent_CryptResync():
return cryptResync(_that);case AudioEvent_VoiceRoute():
return voiceRoute(_that);}
}
/// A variant of `map` that fallback to returning `null`.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case _:
///     return null;
/// }
/// ```

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>({TResult? Function( AudioEvent_AudioVolume value)?  audioVolume,TResult? Function( AudioEvent_UserTalking value)?  userTalking,TResult? Function( AudioEvent_Disconnected value)?  disconnected,TResult? Function( AudioEvent_VoiceProblem value)?  voiceProblem,TResult? Function( AudioEvent_EchoLevels value)?  echoLevels,TResult? Function( AudioEvent_Transmitting value)?  transmitting,TResult? Function( AudioEvent_TunnelVoice value)?  tunnelVoice,TResult? Function( AudioEvent_CryptResync value)?  cryptResync,TResult? Function( AudioEvent_VoiceRoute value)?  voiceRoute,}){
final _that = this;
switch (_that) {
case AudioEvent_AudioVolume() when audioVolume != null:
return audioVolume(_that);case AudioEvent_UserTalking() when userTalking != null:
return userTalking(_that);case AudioEvent_Disconnected() when disconnected != null:
return disconnected(_that);case AudioEvent_VoiceProblem() when voiceProblem != null:
return voiceProblem(_that);case AudioEvent_EchoLevels() when echoLevels != null:
return echoLevels(_that);case AudioEvent_Transmitting() when transmitting != null:
return transmitting(_that);case AudioEvent_TunnelVoice() when tunnelVoice != null:
return tunnelVoice(_that);case AudioEvent_CryptResync() when cryptResync != null:
return cryptResync(_that);case AudioEvent_VoiceRoute() when voiceRoute != null:
return voiceRoute(_that);case _:
  return null;

}
}
/// A variant of `when` that fallback to an `orElse` callback.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case _:
///     return orElse();
/// }
/// ```

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>({TResult Function( double field0)?  audioVolume,TResult Function( int field0,  bool field1)?  userTalking,TResult Function( String field0)?  disconnected,TResult Function( String field0,  String field1)?  voiceProblem,TResult Function( EchoReading field0)?  echoLevels,TResult Function( bool field0)?  transmitting,TResult Function( Uint8List field0)?  tunnelVoice,TResult Function()?  cryptResync,TResult Function( bool field0)?  voiceRoute,required TResult orElse(),}) {final _that = this;
switch (_that) {
case AudioEvent_AudioVolume() when audioVolume != null:
return audioVolume(_that.field0);case AudioEvent_UserTalking() when userTalking != null:
return userTalking(_that.field0,_that.field1);case AudioEvent_Disconnected() when disconnected != null:
return disconnected(_that.field0);case AudioEvent_VoiceProblem() when voiceProblem != null:
return voiceProblem(_that.field0,_that.field1);case AudioEvent_EchoLevels() when echoLevels != null:
return echoLevels(_that.field0);case AudioEvent_Transmitting() when transmitting != null:
return transmitting(_that.field0);case AudioEvent_TunnelVoice() when tunnelVoice != null:
return tunnelVoice(_that.field0);case AudioEvent_CryptResync() when cryptResync != null:
return cryptResync();case AudioEvent_VoiceRoute() when voiceRoute != null:
return voiceRoute(_that.field0);case _:
  return orElse();

}
}
/// A `switch`-like method, using callbacks.
///
/// As opposed to `map`, this offers destructuring.
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case Subclass2(:final field2):
///     return ...;
/// }
/// ```

@optionalTypeArgs TResult when<TResult extends Object?>({required TResult Function( double field0)  audioVolume,required TResult Function( int field0,  bool field1)  userTalking,required TResult Function( String field0)  disconnected,required TResult Function( String field0,  String field1)  voiceProblem,required TResult Function( EchoReading field0)  echoLevels,required TResult Function( bool field0)  transmitting,required TResult Function( Uint8List field0)  tunnelVoice,required TResult Function()  cryptResync,required TResult Function( bool field0)  voiceRoute,}) {final _that = this;
switch (_that) {
case AudioEvent_AudioVolume():
return audioVolume(_that.field0);case AudioEvent_UserTalking():
return userTalking(_that.field0,_that.field1);case AudioEvent_Disconnected():
return disconnected(_that.field0);case AudioEvent_VoiceProblem():
return voiceProblem(_that.field0,_that.field1);case AudioEvent_EchoLevels():
return echoLevels(_that.field0);case AudioEvent_Transmitting():
return transmitting(_that.field0);case AudioEvent_TunnelVoice():
return tunnelVoice(_that.field0);case AudioEvent_CryptResync():
return cryptResync();case AudioEvent_VoiceRoute():
return voiceRoute(_that.field0);}
}
/// A variant of `when` that fallback to returning `null`
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case _:
///     return null;
/// }
/// ```

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>({TResult? Function( double field0)?  audioVolume,TResult? Function( int field0,  bool field1)?  userTalking,TResult? Function( String field0)?  disconnected,TResult? Function( String field0,  String field1)?  voiceProblem,TResult? Function( EchoReading field0)?  echoLevels,TResult? Function( bool field0)?  transmitting,TResult? Function( Uint8List field0)?  tunnelVoice,TResult? Function()?  cryptResync,TResult? Function( bool field0)?  voiceRoute,}) {final _that = this;
switch (_that) {
case AudioEvent_AudioVolume() when audioVolume != null:
return audioVolume(_that.field0);case AudioEvent_UserTalking() when userTalking != null:
return userTalking(_that.field0,_that.field1);case AudioEvent_Disconnected() when disconnected != null:
return disconnected(_that.field0);case AudioEvent_VoiceProblem() when voiceProblem != null:
return voiceProblem(_that.field0,_that.field1);case AudioEvent_EchoLevels() when echoLevels != null:
return echoLevels(_that.field0);case AudioEvent_Transmitting() when transmitting != null:
return transmitting(_that.field0);case AudioEvent_TunnelVoice() when tunnelVoice != null:
return tunnelVoice(_that.field0);case AudioEvent_CryptResync() when cryptResync != null:
return cryptResync();case AudioEvent_VoiceRoute() when voiceRoute != null:
return voiceRoute(_that.field0);case _:
  return null;

}
}

}

/// @nodoc


class AudioEvent_AudioVolume extends AudioEvent {
  const AudioEvent_AudioVolume(this.field0): super._();
  

 final  double field0;

/// Create a copy of AudioEvent
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$AudioEvent_AudioVolumeCopyWith<AudioEvent_AudioVolume> get copyWith => _$AudioEvent_AudioVolumeCopyWithImpl<AudioEvent_AudioVolume>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is AudioEvent_AudioVolume&&(identical(other.field0, field0) || other.field0 == field0));
}


@override
int get hashCode => Object.hash(runtimeType,field0);

@override
String toString() {
  return 'AudioEvent.audioVolume(field0: $field0)';
}


}

/// @nodoc
abstract mixin class $AudioEvent_AudioVolumeCopyWith<$Res> implements $AudioEventCopyWith<$Res> {
  factory $AudioEvent_AudioVolumeCopyWith(AudioEvent_AudioVolume value, $Res Function(AudioEvent_AudioVolume) _then) = _$AudioEvent_AudioVolumeCopyWithImpl;
@useResult
$Res call({
 double field0
});




}
/// @nodoc
class _$AudioEvent_AudioVolumeCopyWithImpl<$Res>
    implements $AudioEvent_AudioVolumeCopyWith<$Res> {
  _$AudioEvent_AudioVolumeCopyWithImpl(this._self, this._then);

  final AudioEvent_AudioVolume _self;
  final $Res Function(AudioEvent_AudioVolume) _then;

/// Create a copy of AudioEvent
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? field0 = null,}) {
  return _then(AudioEvent_AudioVolume(
null == field0 ? _self.field0 : field0 // ignore: cast_nullable_to_non_nullable
as double,
  ));
}


}

/// @nodoc


class AudioEvent_UserTalking extends AudioEvent {
  const AudioEvent_UserTalking(this.field0, this.field1): super._();
  

 final  int field0;
 final  bool field1;

/// Create a copy of AudioEvent
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$AudioEvent_UserTalkingCopyWith<AudioEvent_UserTalking> get copyWith => _$AudioEvent_UserTalkingCopyWithImpl<AudioEvent_UserTalking>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is AudioEvent_UserTalking&&(identical(other.field0, field0) || other.field0 == field0)&&(identical(other.field1, field1) || other.field1 == field1));
}


@override
int get hashCode => Object.hash(runtimeType,field0,field1);

@override
String toString() {
  return 'AudioEvent.userTalking(field0: $field0, field1: $field1)';
}


}

/// @nodoc
abstract mixin class $AudioEvent_UserTalkingCopyWith<$Res> implements $AudioEventCopyWith<$Res> {
  factory $AudioEvent_UserTalkingCopyWith(AudioEvent_UserTalking value, $Res Function(AudioEvent_UserTalking) _then) = _$AudioEvent_UserTalkingCopyWithImpl;
@useResult
$Res call({
 int field0, bool field1
});




}
/// @nodoc
class _$AudioEvent_UserTalkingCopyWithImpl<$Res>
    implements $AudioEvent_UserTalkingCopyWith<$Res> {
  _$AudioEvent_UserTalkingCopyWithImpl(this._self, this._then);

  final AudioEvent_UserTalking _self;
  final $Res Function(AudioEvent_UserTalking) _then;

/// Create a copy of AudioEvent
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? field0 = null,Object? field1 = null,}) {
  return _then(AudioEvent_UserTalking(
null == field0 ? _self.field0 : field0 // ignore: cast_nullable_to_non_nullable
as int,null == field1 ? _self.field1 : field1 // ignore: cast_nullable_to_non_nullable
as bool,
  ));
}


}

/// @nodoc


class AudioEvent_Disconnected extends AudioEvent {
  const AudioEvent_Disconnected(this.field0): super._();
  

 final  String field0;

/// Create a copy of AudioEvent
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$AudioEvent_DisconnectedCopyWith<AudioEvent_Disconnected> get copyWith => _$AudioEvent_DisconnectedCopyWithImpl<AudioEvent_Disconnected>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is AudioEvent_Disconnected&&(identical(other.field0, field0) || other.field0 == field0));
}


@override
int get hashCode => Object.hash(runtimeType,field0);

@override
String toString() {
  return 'AudioEvent.disconnected(field0: $field0)';
}


}

/// @nodoc
abstract mixin class $AudioEvent_DisconnectedCopyWith<$Res> implements $AudioEventCopyWith<$Res> {
  factory $AudioEvent_DisconnectedCopyWith(AudioEvent_Disconnected value, $Res Function(AudioEvent_Disconnected) _then) = _$AudioEvent_DisconnectedCopyWithImpl;
@useResult
$Res call({
 String field0
});




}
/// @nodoc
class _$AudioEvent_DisconnectedCopyWithImpl<$Res>
    implements $AudioEvent_DisconnectedCopyWith<$Res> {
  _$AudioEvent_DisconnectedCopyWithImpl(this._self, this._then);

  final AudioEvent_Disconnected _self;
  final $Res Function(AudioEvent_Disconnected) _then;

/// Create a copy of AudioEvent
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? field0 = null,}) {
  return _then(AudioEvent_Disconnected(
null == field0 ? _self.field0 : field0 // ignore: cast_nullable_to_non_nullable
as String,
  ));
}


}

/// @nodoc


class AudioEvent_VoiceProblem extends AudioEvent {
  const AudioEvent_VoiceProblem(this.field0, this.field1): super._();
  

 final  String field0;
 final  String field1;

/// Create a copy of AudioEvent
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$AudioEvent_VoiceProblemCopyWith<AudioEvent_VoiceProblem> get copyWith => _$AudioEvent_VoiceProblemCopyWithImpl<AudioEvent_VoiceProblem>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is AudioEvent_VoiceProblem&&(identical(other.field0, field0) || other.field0 == field0)&&(identical(other.field1, field1) || other.field1 == field1));
}


@override
int get hashCode => Object.hash(runtimeType,field0,field1);

@override
String toString() {
  return 'AudioEvent.voiceProblem(field0: $field0, field1: $field1)';
}


}

/// @nodoc
abstract mixin class $AudioEvent_VoiceProblemCopyWith<$Res> implements $AudioEventCopyWith<$Res> {
  factory $AudioEvent_VoiceProblemCopyWith(AudioEvent_VoiceProblem value, $Res Function(AudioEvent_VoiceProblem) _then) = _$AudioEvent_VoiceProblemCopyWithImpl;
@useResult
$Res call({
 String field0, String field1
});




}
/// @nodoc
class _$AudioEvent_VoiceProblemCopyWithImpl<$Res>
    implements $AudioEvent_VoiceProblemCopyWith<$Res> {
  _$AudioEvent_VoiceProblemCopyWithImpl(this._self, this._then);

  final AudioEvent_VoiceProblem _self;
  final $Res Function(AudioEvent_VoiceProblem) _then;

/// Create a copy of AudioEvent
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? field0 = null,Object? field1 = null,}) {
  return _then(AudioEvent_VoiceProblem(
null == field0 ? _self.field0 : field0 // ignore: cast_nullable_to_non_nullable
as String,null == field1 ? _self.field1 : field1 // ignore: cast_nullable_to_non_nullable
as String,
  ));
}


}

/// @nodoc


class AudioEvent_EchoLevels extends AudioEvent {
  const AudioEvent_EchoLevels(this.field0): super._();
  

 final  EchoReading field0;

/// Create a copy of AudioEvent
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$AudioEvent_EchoLevelsCopyWith<AudioEvent_EchoLevels> get copyWith => _$AudioEvent_EchoLevelsCopyWithImpl<AudioEvent_EchoLevels>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is AudioEvent_EchoLevels&&(identical(other.field0, field0) || other.field0 == field0));
}


@override
int get hashCode => Object.hash(runtimeType,field0);

@override
String toString() {
  return 'AudioEvent.echoLevels(field0: $field0)';
}


}

/// @nodoc
abstract mixin class $AudioEvent_EchoLevelsCopyWith<$Res> implements $AudioEventCopyWith<$Res> {
  factory $AudioEvent_EchoLevelsCopyWith(AudioEvent_EchoLevels value, $Res Function(AudioEvent_EchoLevels) _then) = _$AudioEvent_EchoLevelsCopyWithImpl;
@useResult
$Res call({
 EchoReading field0
});




}
/// @nodoc
class _$AudioEvent_EchoLevelsCopyWithImpl<$Res>
    implements $AudioEvent_EchoLevelsCopyWith<$Res> {
  _$AudioEvent_EchoLevelsCopyWithImpl(this._self, this._then);

  final AudioEvent_EchoLevels _self;
  final $Res Function(AudioEvent_EchoLevels) _then;

/// Create a copy of AudioEvent
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? field0 = null,}) {
  return _then(AudioEvent_EchoLevels(
null == field0 ? _self.field0 : field0 // ignore: cast_nullable_to_non_nullable
as EchoReading,
  ));
}


}

/// @nodoc


class AudioEvent_Transmitting extends AudioEvent {
  const AudioEvent_Transmitting(this.field0): super._();
  

 final  bool field0;

/// Create a copy of AudioEvent
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$AudioEvent_TransmittingCopyWith<AudioEvent_Transmitting> get copyWith => _$AudioEvent_TransmittingCopyWithImpl<AudioEvent_Transmitting>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is AudioEvent_Transmitting&&(identical(other.field0, field0) || other.field0 == field0));
}


@override
int get hashCode => Object.hash(runtimeType,field0);

@override
String toString() {
  return 'AudioEvent.transmitting(field0: $field0)';
}


}

/// @nodoc
abstract mixin class $AudioEvent_TransmittingCopyWith<$Res> implements $AudioEventCopyWith<$Res> {
  factory $AudioEvent_TransmittingCopyWith(AudioEvent_Transmitting value, $Res Function(AudioEvent_Transmitting) _then) = _$AudioEvent_TransmittingCopyWithImpl;
@useResult
$Res call({
 bool field0
});




}
/// @nodoc
class _$AudioEvent_TransmittingCopyWithImpl<$Res>
    implements $AudioEvent_TransmittingCopyWith<$Res> {
  _$AudioEvent_TransmittingCopyWithImpl(this._self, this._then);

  final AudioEvent_Transmitting _self;
  final $Res Function(AudioEvent_Transmitting) _then;

/// Create a copy of AudioEvent
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? field0 = null,}) {
  return _then(AudioEvent_Transmitting(
null == field0 ? _self.field0 : field0 // ignore: cast_nullable_to_non_nullable
as bool,
  ));
}


}

/// @nodoc


class AudioEvent_TunnelVoice extends AudioEvent {
  const AudioEvent_TunnelVoice(this.field0): super._();
  

 final  Uint8List field0;

/// Create a copy of AudioEvent
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$AudioEvent_TunnelVoiceCopyWith<AudioEvent_TunnelVoice> get copyWith => _$AudioEvent_TunnelVoiceCopyWithImpl<AudioEvent_TunnelVoice>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is AudioEvent_TunnelVoice&&const DeepCollectionEquality().equals(other.field0, field0));
}


@override
int get hashCode => Object.hash(runtimeType,const DeepCollectionEquality().hash(field0));

@override
String toString() {
  return 'AudioEvent.tunnelVoice(field0: $field0)';
}


}

/// @nodoc
abstract mixin class $AudioEvent_TunnelVoiceCopyWith<$Res> implements $AudioEventCopyWith<$Res> {
  factory $AudioEvent_TunnelVoiceCopyWith(AudioEvent_TunnelVoice value, $Res Function(AudioEvent_TunnelVoice) _then) = _$AudioEvent_TunnelVoiceCopyWithImpl;
@useResult
$Res call({
 Uint8List field0
});




}
/// @nodoc
class _$AudioEvent_TunnelVoiceCopyWithImpl<$Res>
    implements $AudioEvent_TunnelVoiceCopyWith<$Res> {
  _$AudioEvent_TunnelVoiceCopyWithImpl(this._self, this._then);

  final AudioEvent_TunnelVoice _self;
  final $Res Function(AudioEvent_TunnelVoice) _then;

/// Create a copy of AudioEvent
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? field0 = null,}) {
  return _then(AudioEvent_TunnelVoice(
null == field0 ? _self.field0 : field0 // ignore: cast_nullable_to_non_nullable
as Uint8List,
  ));
}


}

/// @nodoc


class AudioEvent_CryptResync extends AudioEvent {
  const AudioEvent_CryptResync(): super._();
  






@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is AudioEvent_CryptResync);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'AudioEvent.cryptResync()';
}


}




/// @nodoc


class AudioEvent_VoiceRoute extends AudioEvent {
  const AudioEvent_VoiceRoute(this.field0): super._();
  

 final  bool field0;

/// Create a copy of AudioEvent
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$AudioEvent_VoiceRouteCopyWith<AudioEvent_VoiceRoute> get copyWith => _$AudioEvent_VoiceRouteCopyWithImpl<AudioEvent_VoiceRoute>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is AudioEvent_VoiceRoute&&(identical(other.field0, field0) || other.field0 == field0));
}


@override
int get hashCode => Object.hash(runtimeType,field0);

@override
String toString() {
  return 'AudioEvent.voiceRoute(field0: $field0)';
}


}

/// @nodoc
abstract mixin class $AudioEvent_VoiceRouteCopyWith<$Res> implements $AudioEventCopyWith<$Res> {
  factory $AudioEvent_VoiceRouteCopyWith(AudioEvent_VoiceRoute value, $Res Function(AudioEvent_VoiceRoute) _then) = _$AudioEvent_VoiceRouteCopyWithImpl;
@useResult
$Res call({
 bool field0
});




}
/// @nodoc
class _$AudioEvent_VoiceRouteCopyWithImpl<$Res>
    implements $AudioEvent_VoiceRouteCopyWith<$Res> {
  _$AudioEvent_VoiceRouteCopyWithImpl(this._self, this._then);

  final AudioEvent_VoiceRoute _self;
  final $Res Function(AudioEvent_VoiceRoute) _then;

/// Create a copy of AudioEvent
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? field0 = null,}) {
  return _then(AudioEvent_VoiceRoute(
null == field0 ? _self.field0 : field0 // ignore: cast_nullable_to_non_nullable
as bool,
  ));
}


}

// dart format on
