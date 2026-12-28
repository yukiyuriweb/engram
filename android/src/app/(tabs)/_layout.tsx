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
        name="read-later"
        options={{
          title: 'あとで',
          tabBarIcon: ({ color, size }) => <Ionicons name="bookmark-outline" color={typeof color === 'string' ? color : undefined} size={size} />,
        }}
      />
      <Tabs.Screen
        name="tomes"
        options={{
          title: 'Tome',
          tabBarIcon: ({ color, size }) => <Ionicons name="library-outline" color={typeof color === 'string' ? color : undefined} size={size} />,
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
