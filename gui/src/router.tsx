import { createHashRouter } from 'react-router-dom';
import { AppShell } from './components/AppShell';
import { Home } from './pages/Home';
import { Scan } from './pages/Scan';
import { Translate } from './pages/Translate';
import { Run } from './pages/Run';
import { Libraries } from './pages/Libraries';
import { Catalogue } from './pages/Catalogue';
import { Plugins } from './pages/Plugins';
import { Ai } from './pages/Ai';
import { Updates } from './pages/Updates';
import { History } from './pages/History';
import { Settings } from './pages/Settings';

export const router = createHashRouter([
  {
    path: '/',
    element: <AppShell />,
    children: [
      { index: true, element: <Home /> },
      { path: 'scan', element: <Scan /> },
      { path: 'translate', element: <Translate /> },
      { path: 'run', element: <Run /> },
      { path: 'libraries', element: <Libraries /> },
      { path: 'catalogue', element: <Catalogue /> },
      { path: 'plugins', element: <Plugins /> },
      { path: 'ai', element: <Ai /> },
      { path: 'updates', element: <Updates /> },
      { path: 'history', element: <History /> },
      { path: 'settings', element: <Settings /> },
    ],
  },
]);
