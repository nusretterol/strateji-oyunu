import { memo, useState } from 'react';
import { StyleSheet, View, type LayoutChangeEvent } from 'react-native';
import { GestureDetector, usePanGesture, usePinchGesture, useSimultaneousGestures } from 'react-native-gesture-handler';
import Animated, { useAnimatedStyle, useSharedValue } from 'react-native-reanimated';
import Svg, { Circle, G, Path, Text as SvgText } from 'react-native-svg';

import { MAP_HEIGHT, MAP_REGIONS, MAP_WIDTH, type MapRegion } from '@/game/mapData';
import { colors } from '@/theme';

const MIN_SCALE = 1;
const MAX_SCALE = 5;

type Props = {
  current: string | null; // bulunduğun il
  selected: string | null;
  destination: string | null; // yolculuk hedefi
  onSelect: (name: string) => void;
};

// Kaydırılıp iki parmakla yakınlaştırılabilen il haritası. İllere dokununca seçilir.
export function MapView({ current, selected, destination, onSelect }: Props) {
  const [size, setSize] = useState({ w: 0, h: 0 });
  const scale = useSharedValue(1);
  const tx = useSharedValue(0);
  const ty = useSharedValue(0);
  const fit = size.w && size.h ? Math.min(size.w / MAP_WIDTH, size.h / MAP_HEIGHT) : 0;
  const mapW = MAP_WIDTH * fit;
  const mapH = MAP_HEIGHT * fit;

  const clamp = (v: number, lim: number) => {
    'worklet';
    return Math.max(-lim, Math.min(lim, v));
  };

  const pan = usePanGesture({
    minDistance: 6,
    onUpdate: (e) => {
      'worklet';
      const limX = (mapW * scale.value - mapW) / 2 + mapW * 0.25;
      const limY = (mapH * scale.value - mapH) / 2 + mapH * 0.25;
      tx.value = clamp(tx.value + e.changeX, limX);
      ty.value = clamp(ty.value + e.changeY, limY);
    },
  });

  const pinch = usePinchGesture({
    onUpdate: (e) => {
      'worklet';
      scale.value = Math.max(MIN_SCALE, Math.min(MAX_SCALE, scale.value * e.scaleChange));
    },
  });

  const gesture = useSimultaneousGestures(pan, pinch);

  const style = useAnimatedStyle(() => ({
    transform: [{ translateX: tx.value }, { translateY: ty.value }, { scale: scale.value }],
  }));

  function onLayout(e: LayoutChangeEvent) {
    const { width, height } = e.nativeEvent.layout;
    setSize({ w: width, h: height });
  }

  return (
    <View style={styles.wrap} onLayout={onLayout}>
      {fit > 0 ? (
        <GestureDetector gesture={gesture}>
          <Animated.View style={[{ width: mapW, height: mapH }, style]}>
            <Svg width={mapW} height={mapH} viewBox={`0 0 ${MAP_WIDTH} ${MAP_HEIGHT}`}>
              <Regions current={current} selected={selected} destination={destination} onSelect={onSelect} />
            </Svg>
          </Animated.View>
        </GestureDetector>
      ) : null}
    </View>
  );
}

const Regions = memo(function Regions({ current, selected, destination, onSelect }: Props) {
  const highlighted = [current, destination, selected].filter(Boolean) as string[];
  const byName = (n: string) => MAP_REGIONS.find((r) => r.name === n);
  return (
    <G>
      {MAP_REGIONS.map((r) => (
        <Path
          key={r.name}
          d={r.d}
          fill={fillFor(r, current, selected, destination)}
          stroke={colors.line}
          strokeWidth={0.7}
          onPress={() => onSelect(r.name)}
        />
      ))}
      {/* Vurgulu illerin kenarı ve etiketi en üstte çizilir */}
      {highlighted.map((n, i) => {
        const r = byName(n);
        if (!r) return null;
        const c = n === selected ? colors.gold : n === destination ? colors.money : colors.friend;
        return (
          <G key={`${n}-${i}`}>
            <Path d={r.d} fill="none" stroke={c} strokeWidth={1.6} />
            {n === current ? <Circle cx={r.cx} cy={r.cy} r={3.2} fill={colors.friend} stroke={colors.bg} strokeWidth={1} /> : null}
            {/* Okunurluk için önce koyu kontur, üstüne yazı */}
            <SvgText x={r.cx} y={r.cy - 6} fontSize={11} fontWeight="bold" fill={colors.bg} stroke={colors.bg} strokeWidth={3} textAnchor="middle">
              {r.name}
            </SvgText>
            <SvgText x={r.cx} y={r.cy - 6} fontSize={11} fontWeight="bold" fill={colors.text} textAnchor="middle">
              {r.name}
            </SvgText>
          </G>
        );
      })}
    </G>
  );
});

function fillFor(r: MapRegion, current: string | null, selected: string | null, destination: string | null) {
  if (r.name === selected) return '#5A4B2A';
  if (r.name === current) return '#1F5E52';
  if (r.name === destination) return '#24486B';
  return colors.panelAlt;
}

const styles = StyleSheet.create({
  wrap: {
    flex: 1,
    borderRadius: 14,
    backgroundColor: '#15122C',
    overflow: 'hidden',
    alignItems: 'center',
    justifyContent: 'center',
  },
});
