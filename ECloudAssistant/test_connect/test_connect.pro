QT       += core network
QT       -= gui

CONFIG   += console c++17
CONFIG   -= app_bundle

TEMPLATE = app
TARGET   = test_connect

SOURCES += main.cpp

INCLUDEPATH += $$PWD/../UI/tool \
               $$PWD/../UI/center

HEADERS += $$PWD/../UI/tool/defin.h \
           $$PWD/../UI/tool/ClientConfig.h