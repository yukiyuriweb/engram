import Ionicons from '@expo/vector-icons/Ionicons';
import { Tabs } from 'expo-router';

export default function TabLayout() {
  return (
    <Tabs
      screenOptions={{
        tabBarActiveTintColor: '#9E2A3B',
      }}
    >
      <Tabs.Screen
        name="index"
        options={{
          title: '未読',
          tabBarIcon: ({ color, size }) => <Ionicons name="newspaper-outline" color={typeof color === 'string' ? color : undefined} size={size} />,
        }}
      />
      <Tabs.Screen
        name="feeds"
        options={{
          title: 'フィード',
          tabBarIcon: ({ color, size }) => <Ionicons name="list-outline" color={typeof color === 'string' ? color : undefined} size={size} />,
        }}
      />
      <Tabs.Screen
        name="settings"
        options={{
          title: '設定',
          tabBarIcon: ({ color, size }) => <Ionicons name="settings-outline" color={typeof color === 'string' ? color : undefined} size={size} />,
        }}
      />
    </Tabs>
  );
}
