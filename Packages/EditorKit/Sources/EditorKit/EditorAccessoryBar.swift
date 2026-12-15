#if os(iOS)
    import UIKit

    /// The keyboard accessory bar: formatting and task-token buttons built from
    /// `EditorAccessoryItems`. A tap performs the item's command (token buttons type their sigil);
    /// touch and hold opens the item's menu of whole tokens. Heading and Insert open their menu on tap.
    @MainActor final class EditorAccessoryBar: UIInputView {
        static let barHeight: CGFloat = 44

        var onCommand: ((EditorCommand) -> Void)?
        var onPickDate: (() -> Void)?
        var onDismiss: (() -> Void)?
        let content: EditorAccessoryContent

        private let scrollView = UIScrollView()
        private let stack = UIStackView()

        init(content: EditorAccessoryContent) {
            self.content = content
            super.init(
                frame: CGRect(x: 0, y: 0, width: 320, height: Self.barHeight),
                inputViewStyle: .keyboard
            )
            allowsSelfSizing = true
            build()
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) {
            fatalError("init(coder:) is not used")
        }

        override var intrinsicContentSize: CGSize {
            CGSize(width: UIView.noIntrinsicMetric, height: Self.barHeight)
        }

        // MARK: Layout

        private func build() {
            // Chrome, not text: it cannot grow with Dynamic Type, so the large-content viewer
            // carries the accessibility sizes instead.
            maximumContentSizeCategory = .accessibilityMedium
            addInteraction(UILargeContentViewerInteraction())

            let hide = makeButton(
                symbol: "keyboard.chevron.compact.down", label: "Hide keyboard"
            )
            hide.addAction(UIAction { [weak self] _ in self?.onDismiss?() }, for: .touchUpInside)

            let separator = UIView()
            separator.backgroundColor = .separator

            scrollView.showsHorizontalScrollIndicator = false
            scrollView.alwaysBounceHorizontal = true
            stack.axis = .horizontal
            stack.alignment = .fill
            stack.spacing = 0
            for item in EditorAccessoryItems.items(for: content) {
                stack.addArrangedSubview(button(for: item))
            }

            for view in [scrollView, separator, hide, stack] {
                view.translatesAutoresizingMaskIntoConstraints = false
            }
            addSubview(scrollView)
            addSubview(separator)
            addSubview(hide)
            scrollView.addSubview(stack)

            let hairline = 1 / max(traitCollection.displayScale, 1)
            NSLayoutConstraint.activate([
                hide.trailingAnchor.constraint(equalTo: safeAreaLayoutGuide.trailingAnchor),
                hide.topAnchor.constraint(equalTo: topAnchor),
                hide.bottomAnchor.constraint(equalTo: bottomAnchor),
                separator.trailingAnchor.constraint(equalTo: hide.leadingAnchor),
                separator.widthAnchor.constraint(equalToConstant: hairline),
                separator.topAnchor.constraint(equalTo: topAnchor, constant: 8),
                separator.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
                scrollView.leadingAnchor.constraint(equalTo: safeAreaLayoutGuide.leadingAnchor),
                scrollView.trailingAnchor.constraint(equalTo: separator.leadingAnchor),
                scrollView.topAnchor.constraint(equalTo: topAnchor),
                scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),
                stack.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor),
                stack.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor),
                stack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
                stack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
                stack.heightAnchor.constraint(equalTo: scrollView.frameLayoutGuide.heightAnchor),
            ])
        }

        /// A 44 pt minimum target with the item's symbol and VoiceOver / large-content label.
        private func makeButton(symbol: String, label: String) -> UIButton {
            var configuration = UIButton.Configuration.plain()
            configuration.image = UIImage(
                systemName: symbol,
                withConfiguration: UIImage.SymbolConfiguration(textStyle: .body)
            )
            configuration.baseForegroundColor = .label
            configuration.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 10, bottom: 0, trailing: 10)
            let button = UIButton(configuration: configuration)
            button.translatesAutoresizingMaskIntoConstraints = false
            button.widthAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
            button.accessibilityLabel = label
            button.showsLargeContentViewer = true
            button.largeContentTitle = label
            button.largeContentImage = UIImage(systemName: symbol)
            return button
        }

        private func button(for item: EditorAccessoryItem) -> UIButton {
            let button = makeButton(symbol: item.symbol, label: item.label)
            if let command = item.command {
                button.addAction(UIAction { [weak self] _ in self?.onCommand?(command) }, for: .touchUpInside)
            }
            guard !item.alternatives.isEmpty else { return button }

            var children: [UIMenuElement] = item.alternatives.map { alternative in
                UIAction(title: alternative.title) { [weak self] _ in self?.onCommand?(alternative.command) }
            }
            var customActions = item.alternatives.map { alternative in
                UIAccessibilityCustomAction(name: alternative.title) { [weak self] _ in
                    self?.onCommand?(alternative.command)
                    return true
                }
            }
            if item.offersDatePicker {
                let pick = UIAction(title: "Pick Date…", image: UIImage(systemName: "calendar")) { [weak self] _ in
                    self?.onPickDate?()
                }
                children.append(UIMenu(options: .displayInline, children: [pick]))
                customActions.append(UIAccessibilityCustomAction(name: "Pick Date…") { [weak self] _ in
                    self?.onPickDate?()
                    return true
                })
            }
            button.menu = UIMenu(children: children)
            button.showsMenuAsPrimaryAction = item.menuIsPrimary
            if !item.menuIsPrimary {
                button.accessibilityHint = "Touch and hold for choices"
                button.accessibilityCustomActions = customActions
            }
            return button
        }
    }

    /// Replaces the keyboard while the user picks a date for the ">" token.
    @MainActor final class EditorDatePickerInput: UIInputView {
        var onInsert: ((Date) -> Void)?
        var onCancel: (() -> Void)?

        private let picker = UIDatePicker()

        init() {
            super.init(frame: CGRect(x: 0, y: 0, width: 320, height: 300), inputViewStyle: .keyboard)
            allowsSelfSizing = true

            let cancel = UIButton(configuration: .plain())
            cancel.configuration?.title = "Cancel"
            cancel.addAction(UIAction { [weak self] _ in self?.onCancel?() }, for: .touchUpInside)

            let insert = UIButton(configuration: .prominentGlass())
            insert.configuration?.title = "Insert Date"
            for button in [cancel, insert] {
                button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
            }
            insert.addAction(UIAction { [weak self] _ in
                guard let self else { return }
                onInsert?(picker.date)
            }, for: .touchUpInside)

            picker.datePickerMode = .date
            picker.preferredDatePickerStyle = .wheels

            let row = UIStackView(arrangedSubviews: [cancel, UIView(), insert])
            row.axis = .horizontal
            row.alignment = .center
            for view in [row, picker] {
                view.translatesAutoresizingMaskIntoConstraints = false
                addSubview(view)
            }
            NSLayoutConstraint.activate([
                row.topAnchor.constraint(equalTo: topAnchor, constant: 8),
                row.leadingAnchor.constraint(equalTo: safeAreaLayoutGuide.leadingAnchor, constant: 12),
                row.trailingAnchor.constraint(equalTo: safeAreaLayoutGuide.trailingAnchor, constant: -12),
                row.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
                picker.topAnchor.constraint(equalTo: row.bottomAnchor),
                picker.leadingAnchor.constraint(equalTo: leadingAnchor),
                picker.trailingAnchor.constraint(equalTo: trailingAnchor),
                picker.bottomAnchor.constraint(equalTo: safeAreaLayoutGuide.bottomAnchor),
            ])
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) {
            fatalError("init(coder:) is not used")
        }
    }
#endif
