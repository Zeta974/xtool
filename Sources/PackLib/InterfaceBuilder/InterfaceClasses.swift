/// The UIKit classes of Interface Builder's elements.
enum InterfaceClasses {
    static let views = [
        "view": "UIView", "window": "UIWindow", "containerView": "UIView", "label": "UILabel", "imageView": "UIImageView",
        "stackView": "UIStackView", "button": "UIButton", "textField": "UITextField", "textView": "UITextView",
        "switch": "UISwitch", "slider": "UISlider", "segmentedControl": "UISegmentedControl", "stepper": "UIStepper",
        "progressView": "UIProgressView", "activityIndicatorView": "UIActivityIndicatorView",
        "pageControl": "UIPageControl", "datePicker": "UIDatePicker", "pickerView": "UIPickerView",
        "colorWell": "UIColorWell", "searchBar": "UISearchBar", "wkWebView": "WKWebView", "mapView": "MKMapView",
        "scrollView": "UIScrollView", "visualEffectView": "UIVisualEffectView", "toolbar": "UIToolbar",
        "navigationBar": "UINavigationBar", "tabBar": "UITabBar", "tableView": "UITableView",
        "tableViewCell": "UITableViewCell", "tableViewCellContentView": "UITableViewCellContentView",
        "refreshControl": "UIRefreshControl", "collectionView": "UICollectionView",
        "collectionViewCell": "UICollectionViewCell", "collectionViewCellContentView": "UIView",
        "collectionReusableView": "UICollectionReusableView", "glkView": "GLKView",
    ]

    static let controllers = [
        "viewController": "UIViewController", "tableViewController": "UITableViewController",
        "collectionViewController": "UICollectionViewController",
        "navigationController": "UINavigationController", "tabBarController": "UITabBarController",
        "splitViewController": "UISplitViewController", "pageViewController": "UIPageViewController",
        "avPlayerViewController": "AVPlayerViewController", "glkViewController": "GLKViewController",
        "hostingController": "UIViewController",
        "viewControllerPlaceholder": "UIStoryboardViewControllerPlaceholder",
    ]

    static let gestureRecognizers = [
        "tapGestureRecognizer": "UITapGestureRecognizer", "panGestureRecognizer": "UIPanGestureRecognizer",
        "pinchGestureRecognizer": "UIPinchGestureRecognizer", "rotationGestureRecognizer": "UIRotationGestureRecognizer",
        "swipeGestureRecognizer": "UISwipeGestureRecognizer",
        // Interface Builder's own spelling.
        "pongPressGestureRecognizer": "UILongPressGestureRecognizer",
        "screenEdgePanGestureRecognizer": "UIScreenEdgePanGestureRecognizer",
    ]

    static let others = [
        "navigationItem": "UINavigationItem", "barButtonItem": "UIBarButtonItem", "tabBarItem": "UITabBarItem",
        "navigationBarAppearance": "UINavigationBarAppearance", "tabBarAppearance": "UITabBarAppearance",
        "customObject": "UICustomObject", "placeholder": "UIProxyObject",
        "collectionViewFlowLayout": "UICollectionViewFlowLayout", "collectionViewLayout": "UICollectionViewLayout",
        "tableViewSection": "UITableViewSection",
    ]

    static let segueTemplates = [
        "show": "UIStoryboardShowSegueTemplate", "showDetail": "UIStoryboardShowSegueTemplate",
        "presentation": "UIStoryboardPresentationSegueTemplate", "custom": "UIStoryboardSegueTemplate",
        "popoverPresentation": "UIStoryboardPopoverPresentationSegueTemplate",
        "push": "UIStoryboardPushSegueTemplate", "modal": "UIStoryboardModalSegueTemplate",
        "embed": "UIStoryboardEmbedSegueTemplate", "unwind": "UIStoryboardUnwindSegueTemplate",
    ]

    static func name(of element: CoreDataModel.Element) -> String? {
        views[element.name] ?? controllers[element.name] ?? gestureRecognizers[element.name] ?? others[element.name]
            ?? (element.name == "segue" ? segueTemplates[element.attributes["kind"] ?? ""] : nil)
    }
}
