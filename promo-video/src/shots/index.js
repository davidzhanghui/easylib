import {
  OpeningView, buildOpening,
  BookshelfView, buildBookshelf,
  ThemesView, buildThemes,
  AnnotationsView, buildAnnotations,
  AnalyticsView, buildAnalytics,
  OutroView, buildOutro,
} from './easylib.jsx';

export const SHOT_VIEWS = {
  opening: OpeningView,
  bookshelf: BookshelfView,
  themes: ThemesView,
  annotations: AnnotationsView,
  analytics: AnalyticsView,
  outro: OutroView,
};

export const SHOT_BUILDERS = {
  opening: buildOpening,
  bookshelf: buildBookshelf,
  themes: buildThemes,
  annotations: buildAnnotations,
  analytics: buildAnalytics,
  outro: buildOutro,
};
