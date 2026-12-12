// 构建 Lumen 的 dmabuf 插件用：插件不用 QML，这里只把 QtWaylandCompositor 头文件里的 QML 注册宏定义为空。
// 这些宏只给 moc 加类信息，不影响类的内存布局。
#pragma once
#define QML_ELEMENT
#define QML_ANONYMOUS
#define QML_SINGLETON
#define QML_UNCREATABLE(x)
#define QML_NAMED_ELEMENT(x)
#define QML_ADDED_IN_VERSION(a, b)
#define QML_ADDED_IN_MINOR_VERSION(a)
#define QML_EXTENDED(x)
#define QML_EXTENDED_NAMESPACE(x)
#define QML_FOREIGN(x)
#define QML_ATTACHED(x)
#define QML_INTERFACE
#define QML_IMPLEMENTS_INTERFACES(x)
#define QML_LIST_PROPERTY_ASSIGN_BEHAVIOR_APPEND
#define QML_VALUE_TYPE(x)
