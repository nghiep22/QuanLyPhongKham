import { useFocusEffect } from '@react-navigation/native';
import { useCallback, useState } from 'react';
import { AppState } from 'react-native';

export function useAppointmentClock() {
  const [now, setNow] = useState(Date.now);

  useFocusEffect(useCallback(() => {
    const update = () => setNow(Date.now());
    update();
    const timer = setInterval(update, 30_000);
    const subscription = AppState.addEventListener('change', (state) => {
      if (state === 'active') update();
    });
    return () => {
      clearInterval(timer);
      subscription.remove();
    };
  }, []));

  return now;
}
