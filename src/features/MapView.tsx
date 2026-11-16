import { memo, useEffect, useRef, useState } from 'react';
import { StyleSheet, View, type LayoutChangeEvent } from 'react-native';
import { GestureDetector, usePanGesture, usePinchGesture, useSimultaneousGestures } from 'react-native-gesture-handler';
import Animated, { useAnimatedStyle, useSharedValue } from 'react-native-reanimated';
import { scheduleOnRN } from 'react-native-worklets';
import Svg, { Circle, G, Path, Text as SvgText } from 'react-native-svg';

import { HOME_BOX, MAP_HEIGHT, MAP_REGIONS, MAP_WIDTH } from '@/game/mapData';
import { colors } from '@/theme';

const MIN_SCALE = 1;
const MAX_SCALE = 14;
// Harita Türkiye'ye yakınlaşmış açılır; bu açılış yakınlığının 1,7 katından sonra tüm il adları görünür
const HOME_SCALE = Math.min(MAX_SCALE, 0.92 * Math.min(MAP_WIDTH / (HOME_BOX[2] - HOME_BOX[0]), MAP_HEIGHT / (HOME_BOX[3] - HOME_BOX[1])));
const LABEL_SCALE = HOME_SCALE * 1.7;

// Ülke adları: uzaktan bakınca her ülkenin bölgelerinin ortasında yazar
const COUNTRY_LABELS = (() => {
  const acc: Record<string, { x: number; y: number; n: number }> = {};
  for (const r of MAP_REGIONS) {
    const a = (acc[r.country] ??= { x: 0, y: 0, n: 0 });
    a.x += r.cx;
    a.y += r.cy;
    a.n += 1;
  }
  return Object.entries(acc).map(([name, a]) => ({ name, x: a.x / a.n, y: a.y / a.n }));
})();

type Props = {
  current: string | null; // bulunduğun il
  selected: string | null;
  destination: string | null; // yolculuk hedefi
  fills: Record<string, string>; // il adı → dolgu rengi (gelişmişlik ya da devlet)
  marked?: string[]; // savaş olan iller
  onSelect: (name: string) => void;
};

// Kaydırılıp iki parmakla yakınlaştırılabilen il haritası. İllere dokununca seçilir.
export function MapView({ current, selected, destination, fills, marked, onSelect }: Props) {
  const [size, setSize] = useState({ w: 0, h: 0 });
  const [labels, setLabels] = useState(false);
  const [overview, setOverview] = useState(false);
  const scale = useSharedValue(HOME_SCALE);
  const tx = useSharedValue(0);
  const ty = useSharedValue(0);
  const fit = size.w && size.h ? Math.min(size.w / MAP_WIDTH, size.h / MAP_HEIGHT) : 0;
  const mapW = MAP_WIDTH * fit;
  const mapH = MAP_HEIGHT * fit;
  const placed = useRef(false);

  // İlk açılışta Türkiye ortalanır
  useEffect(() => {
    if (!fit || placed.current) return;
    placed.current = true;
    const cx = ((HOME_BOX[0] + HOME_BOX[2]) / 2) * fit;
    const cy = ((HOME_BOX[1] + HOME_BOX[3]) / 2) * fit;
    scale.value = HOME_SCALE;
    tx.value = -(cx - mapW / 2) * HOME_SCALE;
    ty.value = -(cy - mapH / 2) * HOME_SCALE;
  }, [fit, mapW, mapH, scale, tx, ty]);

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
    onDeactivate: () => {
      'worklet';
      scheduleOnRN(setLabels, scale.value >= LABEL_SCALE);
      scheduleOnRN(setOverview, scale.value < HOME_SCALE * 0.8);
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
              <Regions
                current={current}
                selected={selected}
                destination={destination}
                fills={fills}
                marked={marked}
                onSelect={onSelect}
                labels={labels}
                overview={overview}
              />
            </Svg>
          </Animated.View>
        </GestureDetector>
      ) : null}
    </View>
  );
}

const Regions = memo(function Regions({
  current,
  selected,
  destination,
  fills,
  marked = [],
  onSelect,
  labels,
  overview,
}: Props & { labels: boolean; overview: boolean }) {
  const highlighted = [current, destination, selected].filter(Boolean) as string[];
  const byName = (n: string) => MAP_REGIONS.find((r) => r.name === n);
  return (
    <G>
      {/* İller gelişmişlik renginde; koyu ve keskin sınır çizgisi */}
      {MAP_REGIONS.map((r) => (
        <Path
          key={r.name}
          d={r.d}
          fill={fills[r.name] ?? colors.panelAlt}
          fillOpacity={r.country === 'Türkiye' ? 0.8 : 0.6}
          stroke={colors.bg}
          strokeWidth={1.1}
          strokeLinejoin="round"
          onPress={() => onSelect(r.name)}
        />
      ))}
      {/* Savaş olan iller: kırmızı kesikli çerçeve */}
      {marked.map((n) => {
        const r = byName(n);
        return r ? (
          <Path key={`w-${n}`} d={r.d} fill="none" stroke={colors.enemy} strokeWidth={2} strokeDasharray="4,3" />
        ) : null;
      })}
      {/* Uzaktan: ülke adları */}
      {overview
        ? COUNTRY_LABELS.map((c) => (
            <SvgText
              key={`c-${c.name}`}
              x={c.x}
              y={c.y}
              fontSize={c.name === 'Türkiye' ? 26 : 18}
              fontWeight="bold"
              fill={colors.text}
              fillOpacity={0.35}
              textAnchor="middle">
              {c.name.toLocaleUpperCase('tr-TR')}
            </SvgText>
          ))
        : null}
      {/* Yakınlaşınca tüm il adları */}
      {labels
        ? MAP_REGIONS.filter((r) => !highlighted.includes(r.name)).map((r) => (
            <SvgText
              key={`l-${r.name}`}
              x={r.cx}
              y={r.cy + 2}
              fontSize={6.5}
              fontWeight="bold"
              fill={colors.bg}
              textAnchor="middle">
              {r.name}
            </SvgText>
          ))
        : null}
      {/* Vurgulu illerin kenarı ve etiketi en üstte çizilir */}
      {highlighted.map((n, i) => {
        const r = byName(n);
        if (!r) return null;
        const c = n === selected ? colors.text : n === destination ? colors.money : colors.friend;
        return (
          <G key={`${n}-${i}`}>
            <Path d={r.d} fill="none" stroke={colors.bg} strokeWidth={3.4} strokeLinejoin="round" />
            <Path d={r.d} fill="none" stroke={c} strokeWidth={1.8} strokeLinejoin="round" />
            {n === current ? <Circle cx={r.cx} cy={r.cy} r={3.2} fill={colors.friend} stroke={colors.bg} strokeWidth={1.2} /> : null}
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
