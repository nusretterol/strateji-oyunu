import AsyncStorage from '@react-native-async-storage/async-storage';
import { createAudioPlayer, setAudioModeAsync, type AudioPlayer } from 'expo-audio';
import { Platform } from 'react-native';
import { useSyncExternalStore } from 'react';

// Oyun sesleri: kısa efektler. Telefon sessizdeyse çalmaz, oyuncunun müziğini kesmez.
const sources = {
  tap: require('../../assets/sounds/tap.wav'),
  reward: require('../../assets/sounds/reward.wav'),
  error: require('../../assets/sounds/error.wav'),
  hit: require('../../assets/sounds/hit.wav'),
  ding: require('../../assets/sounds/ding.wav'),
  levelup: require('../../assets/sounds/levelup.wav'),
} as const;
export type SoundName = keyof typeof sources;

const volumes: Record<SoundName, number> = { tap: 0.35, reward: 0.8, error: 0.7, hit: 0.8, ding: 0.8, levelup: 0.9 };
const KEY = 'sv.sound_on';
const players: Partial<Record<SoundName, AudioPlayer>> = {};
let enabled = true;
let initialized = false;
const listeners = new Set<() => void>();

async function init() {
  if (initialized) return;
  initialized = true;
  try {
    enabled = (await AsyncStorage.getItem(KEY)) !== '0';
    listeners.forEach((l) => l());
    await setAudioModeAsync({ playsInSilentMode: false, interruptionMode: 'mixWithOthers', shouldPlayInBackground: false });
  } catch {
    // Ses kurulamazsa oyun sessiz devam eder
  }
}
init();

export function playSound(name: SoundName) {
  if (!enabled || Platform.OS === 'web') return;
  try {
    let p = players[name];
    if (!p) {
      p = createAudioPlayer(sources[name]);
      p.volume = volumes[name];
      players[name] = p;
    }
    p.seekTo(0);
    p.play();
  } catch {
    // Ses çalınamazsa sessizce geçilir
  }
}

export function setSoundEnabled(on: boolean) {
  enabled = on;
  AsyncStorage.setItem(KEY, on ? '1' : '0').catch(() => {});
  listeners.forEach((l) => l());
}

export function useSoundEnabled() {
  return useSyncExternalStore(
    (l) => {
      listeners.add(l);
      return () => listeners.delete(l);
    },
    () => enabled,
    () => enabled,
  );
}
